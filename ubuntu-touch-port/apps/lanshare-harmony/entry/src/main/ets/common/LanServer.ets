/**
 * 局域网服务：UDP 广播发现 + HTTP 接收端（与 UT 端协议 v1 对齐）。
 * 鸿蒙没有现成的 HTTP server，这里直接用 TCPSocketServer 解析 HTTP/1.1。
 */
import { socket, connection } from '@kit.NetworkKit';
import { Store } from './Store';
import { Msg, PeerInfo, PROTO, PROTO_V, UDP_PORT, nowMs, randHex, safeName,
  WireBeacon, WireMeMini, MeInfo } from './Protocol';
import { reversePair } from './PeerApi';

class ConnBuf {
  data: Uint8Array = new Uint8Array(0);
}

interface PingBody {
  proto?: string;
  v?: number;
  id?: string;
  name?: string;
  plat?: string;
  port?: number;
}

interface PairFrom {
  id?: string;
  name?: string;
  plat?: string;
  port?: number;
}

interface PairBody {
  pin?: string;
  back?: string;
  from?: PairFrom;
}

interface TextBody {
  mid?: string;
  text?: string;
  ts?: number;
  from?: PairFrom;
}

export class LanServer {
  static i: LanServer = new LanServer();

  private tcp: socket.TCPSocketServer | undefined = undefined;
  private udp: socket.UDPSocket | undefined = undefined;
  private bufs: Map<number, ConnBuf> = new Map<number, ConnBuf>();
  private timer: number = -1;
  private running: boolean = false;
  private store: Store = Store.i;
  ip: string = '';
  onChange: () => void = () => {};

  get port(): number {
    return this.store.port;
  }

  async start(): Promise<void> {
    if (this.running) {
      return;
    }
    this.running = true;
    this.ip = await this.detectIp();
    await this.startUdp();
    await this.startTcp();
    this.timer = setInterval(() => {
      this.beacon();
    }, 3000);
    this.beacon();
  }

  async startTcp(): Promise<void> {
    const srv: socket.TCPSocketServer = socket.constructTCPSocketServerInstance();
    let port: number = UDP_PORT;
    for (let i = 0; i < 12; i++) {
      const tryPort: number = UDP_PORT + i;
      try {
        await srv.listen({ address: '0.0.0.0', port: tryPort, family: 1 });
        port = tryPort;
        break;
      } catch (e) {
        continue;
      }
    }
    this.store.port = port;
    this.store.saveState();
    srv.on('connect', (client: socket.TCPSocketConnection) => {
      this.onConnect(client);
    });
    this.tcp = srv;
  }

  private onConnect(client: socket.TCPSocketConnection): void {
    const key: number = client.clientId;
    const buf: ConnBuf = new ConnBuf();
    this.bufs.set(key, buf);
    client.on('message', (info: socket.SocketMessageInfo) => {
      const chunk: Uint8Array = new Uint8Array(info.message);
      this.onData(client, key, chunk);
    });
    client.on('close', () => {
      this.bufs.delete(key);
    });
  }

  private onData(client: socket.TCPSocketConnection, key: number, chunk: Uint8Array): void {
    const buf: ConnBuf | undefined = this.bufs.get(key);
    if (buf === undefined) {
      return;
    }
    const merged: Uint8Array = new Uint8Array(buf.data.length + chunk.length);
    merged.set(buf.data, 0);
    merged.set(chunk, buf.data.length);
    buf.data = merged;

    const data: Uint8Array = buf.data;
    let headEnd: number = -1;
    for (let i = 0; i + 3 < data.length; i++) {
      if (data[i] === 13 && data[i + 1] === 10 && data[i + 2] === 13 && data[i + 3] === 10) {
        headEnd = i;
        break;
      }
    }
    if (headEnd < 0) {
      return;
    }
    const head: string = this.ascii(data, headEnd);
    const lines: string[] = head.split('\r\n');
    if (lines.length === 0) {
      return;
    }
    const first: string[] = lines[0].split(' ');
    if (first.length < 2) {
      return;
    }
    const method: string = first[0];
    const target: string = first[1];

    let contentLength: number = 0;
    for (let i = 1; i < lines.length; i++) {
      const line: string = lines[i];
      const idx: number = line.indexOf(':');
      if (idx <= 0) {
        continue;
      }
      const key2: string = line.substring(0, idx).trim().toLowerCase();
      const val: string = line.substring(idx + 1).trim();
      if (key2 === 'content-length') {
        contentLength = parseInt(val, 10);
      }
    }
    const bodyStart: number = headEnd + 4;
    if (data.length < bodyStart + contentLength) {
      return;   // 等 body 到齐
    }
    const body: Uint8Array = data.slice(bodyStart, bodyStart + contentLength);
    this.bufs.set(key, new ConnBuf());
    this.route(client, method, target, lines, body);
  }

  private route(client: socket.TCPSocketConnection, method: string, target: string,
                lines: string[], body: Uint8Array): void {
    const qIdx: number = target.indexOf('?');
    const path: string = qIdx >= 0 ? target.substring(0, qIdx) : target;
    const query: Map<string, string> = new Map<string, string>();
    if (qIdx >= 0) {
      const qs: string = target.substring(qIdx + 1);
      const pairs: string[] = qs.split('&');
      for (let i = 0; i < pairs.length; i++) {
        const kv: string[] = pairs[i].split('=');
        if (kv.length >= 1 && kv[0].length > 0) {
          query.set(kv[0], kv.length > 1 ? decodeURIComponent(kv[1]) : '');
        }
      }
    }
    const headers: Map<string, string> = new Map<string, string>();
    for (let i = 1; i < lines.length; i++) {
      const idx: number = lines[i].indexOf(':');
      if (idx > 0) {
        headers.set(lines[i].substring(0, idx).trim().toLowerCase(),
          lines[i].substring(idx + 1).trim());
      }
    }

    if (path === '/api/ping') {
      this.sendJson(client, 200, this.pingJson());
      return;
    }
    if (path === '/api/pair' && method === 'POST') {
      this.handlePair(client, body);
      return;
    }
    if (path === '/api/state') {
      if (!this.authed(headers, query)) {
        this.sendJson(client, 401, '{"ok":false,"err":"unauthorized"}');
        return;
      }
      this.sendJson(client, 200, this.stateJson());
      return;
    }
    if (path === '/api/text' && method === 'POST') {
      if (!this.authed(headers, query)) {
        this.sendJson(client, 401, '{"ok":false,"err":"unauthorized"}');
        return;
      }
      this.handleText(client, body, headers);
      return;
    }
    if (path === '/api/file' && method === 'POST') {
      if (!this.authed(headers, query)) {
        this.sendJson(client, 401, '{"ok":false,"err":"unauthorized"}');
        return;
      }
      this.handleFile(client, body, headers, query);
      return;
    }
    this.sendJson(client, 404, '{"ok":false,"err":"notfound"}');
  }

  // ------------------------------------------------------------ 各接口

  private pingJson(): string {
    const p: WireBeacon = {
      proto: PROTO,
      v: PROTO_V,
      id: this.store.id,
      name: this.store.name,
      plat: 'harmony',
      port: this.store.port
    };
    return JSON.stringify(p);
  }

  private stateJson(): string {
    const msgs: Msg[] = this.store.msgs.slice(-300);
    const meObj: MeInfo = this.store.me();
    meObj.ip = this.ip;
    return `{"ok":true,"me":${JSON.stringify(meObj)},"peers":${JSON.stringify(this.store.peers)},` +
      `"msgs":${JSON.stringify(msgs)},"lastSeq":${this.store.seq}}`;
  }

  private authed(headers: Map<string, string>, query: Map<string, string>): boolean {
    let tok: string = headers.get('x-token') ?? '';
    if (tok.length === 0) {
      tok = query.get('token') ?? '';
    }
    if (tok.length === 0) {
      return false;
    }
    for (let i = 0; i < this.store.tokens.length; i++) {
      if (this.store.tokens[i] === tok) {
        return true;
      }
    }
    return false;
  }

  private handlePair(client: socket.TCPSocketConnection, body: Uint8Array): void {
    let d: PairBody = {};
    try {
      d = JSON.parse(this.utf8(body)) as PairBody;
    } catch (e) {
      this.sendJson(client, 400, '{"ok":false,"err":"badjson"}');
      return;
    }
    const pin: string = d.pin ?? '';
    if (pin !== this.store.pin) {
      this.sendJson(client, 200, '{"ok":false,"err":"badpin"}');
      return;
    }
    const token: string = randHex(32);
    this.store.tokens.push(token);
    const from: PairFrom = d.from ?? {};
    const fid: string = from.id ?? '';
    if (fid.length > 0) {
      const p: PeerInfo = this.store.touchPeer(fid, from.name ?? '', from.plat ?? '',
        this.remoteIp, from.port ?? 0);
      p.token = p.token;   // 对端的 token 由反向配对写入
    }
    this.store.saveState();
    const meMini: WireMeMini = {
      id: this.store.id,
      name: this.store.name,
      plat: 'harmony'
    };
    this.sendJson(client, 200, `{"ok":true,"token":"${token}","me":${JSON.stringify(meMini)}}`);
    const back: string = d.back ?? '';
    if (fid.length > 0 && back.length === 4) {
      reversePair(fid, back).then(() => {
        this.onChange();
      }).catch(() => {});
    }
  }

  private handleText(client: socket.TCPSocketConnection, body: Uint8Array,
                     headers: Map<string, string>): void {
    let d: TextBody = {};
    try {
      d = JSON.parse(this.utf8(body)) as TextBody;
    } catch (e) {
      this.sendJson(client, 400, '{"ok":false,"err":"badjson"}');
      return;
    }
    const text: string = (d.text ?? '').trim();
    if (text.length === 0) {
      this.sendJson(client, 400, '{"ok":false,"err":"empty"}');
      return;
    }
    const from: PairFrom = d.from ?? {};
    const pid: string = from.id ?? (headers.get('x-ls-id') ?? '');
    const pname: string = from.name ?? this.decodeHeader(headers.get('x-ls-name') ?? '');
    if (pid.length > 0) {
      this.store.touchPeer(pid, pname, from.plat ?? '', this.remoteIp, from.port ?? 0);
    }
    const m: Msg = new Msg();
    m.mid = d.mid ?? randHex(16);
    m.dir = 'in';
    m.kind = 'text';
    m.text = text;
    m.peerId = pid;
    m.peerName = pname.length > 0 ? pname : '对方';
    m.ts = d.ts ?? nowMs();
    m.state = 'ok';
    const saved: Msg = this.store.append(m);
    this.onChange();
    this.sendJson(client, 200, `{"ok":true,"seq":${saved.seq}}`);
  }

  private handleFile(client: socket.TCPSocketConnection, body: Uint8Array,
                     headers: Map<string, string>, query: Map<string, string>): void {
    const name: string = safeName(query.get('name') ?? 'file');
    const mime: string = query.get('mime') ?? 'application/octet-stream';
    const mid: string = query.get('mid') ?? randHex(16);
    const dest: string = this.store.uniquePath(name);
    const ab: ArrayBuffer = body.buffer.slice(body.byteOffset, body.byteOffset + body.byteLength);
    let okWrite: boolean = true;
    try {
      this.store.writeBytes(dest, ab);
    } catch (e) {
      okWrite = false;
    }
    if (!okWrite) {
      this.sendJson(client, 500, '{"ok":false,"err":"writefail"}');
      return;
    }
    const pid: string = headers.get('x-ls-id') ?? '';
    const pname: string = this.decodeHeader(headers.get('x-ls-name') ?? '');
    if (pid.length > 0) {
      this.store.touchPeer(pid, pname, '', this.remoteIp, 0);
    }
    const m: Msg = new Msg();
    m.mid = mid;
    m.dir = 'in';
    m.kind = 'file';
    m.fname = dest.substring(dest.lastIndexOf('/') + 1);
    m.fsize = body.byteLength;
    m.fmime = mime;
    m.fpath = dest;
    m.peerId = pid;
    m.peerName = pname.length > 0 ? pname : '对方';
    m.ts = nowMs();
    m.state = 'ok';
    this.store.append(m);
    this.onChange();
    this.sendJson(client, 200, `{"ok":true,"seq":${this.store.seq},"name":${JSON.stringify(m.fname)}}`);
  }

  remoteIp: string = '';

  // ------------------------------------------------------------ UDP

  private async startUdp(): Promise<void> {
    const udp: socket.UDPSocket = socket.constructUDPSocketInstance();
    try {
      await udp.bind({ address: '0.0.0.0', port: UDP_PORT, family: 1 });
      await udp.setExtraOptions({ broadcast: true, reuseAddress: true });
      udp.on('message', (info: socket.SocketMessageInfo) => {
        this.onUdp(info.message, info.remoteInfo.address);
      });
      this.udp = udp;
    } catch (e) {
      this.udp = undefined;
    }
  }

  private onUdp(message: ArrayBuffer, addr: string): void {
    let d: PingBody = {};
    try {
      d = JSON.parse(this.utf8(new Uint8Array(message))) as PingBody;
    } catch (e) {
      return;
    }
    if ((d.proto ?? '') !== PROTO) {
      return;
    }
    const id: string = d.id ?? '';
    if (id.length === 0 || id === this.store.id) {
      return;
    }
    this.store.touchPeer(id, d.name ?? '', d.plat ?? '', addr, d.port ?? UDP_PORT);
    this.onChange();
  }

  private beacon(): void {
    const udp: socket.UDPSocket | undefined = this.udp;
    if (udp === undefined) {
      return;
    }
    const p: WireBeacon = {
      proto: PROTO,
      v: PROTO_V,
      id: this.store.id,
      name: this.store.name,
      plat: 'harmony',
      port: this.store.port
    };
    const payload: string = JSON.stringify(p);
    const all: socket.NetAddress = { address: '255.255.255.255', port: UDP_PORT };
    const opt: socket.UDPSendOptions = { data: payload, address: all };
    udp.send(opt).catch(() => {});
    const parts: string[] = this.ip.split('.');
    if (parts.length === 4) {
      const bcast: string = `${parts[0]}.${parts[1]}.${parts[2]}.255`;
      const addr: socket.NetAddress = { address: bcast, port: UDP_PORT };
      const opt2: socket.UDPSendOptions = { data: payload, address: addr };
      udp.send(opt2).catch(() => {});
    }
  }

  private async detectIp(): Promise<string> {
    try {
      const net: connection.NetHandle = await connection.getDefaultNet();
      const props: connection.ConnectionProperties =
        await connection.getConnectionProperties(net);
      for (let i = 0; i < props.linkAddresses.length; i++) {
        const addrs = props.linkAddresses[i].address;
        if (addrs.address.indexOf(':') < 0) {
          return addrs.address;
        }
      }
    } catch (e) {
      return '';
    }
    return '';
  }

  async refreshIp(): Promise<void> {
    const ip: string = await this.detectIp();
    if (ip.length > 0) {
      this.ip = ip;
    }
  }

  // ------------------------------------------------------------ 工具

  private sendJson(client: socket.TCPSocketConnection, code: number, json: string): void {
    const body: Uint8Array = this.encode(json);
    const head: string = `HTTP/1.1 ${code} ${code === 200 ? 'OK' : 'ERR'}\r\n` +
      `Content-Type: application/json; charset=utf-8\r\n` +
      `Content-Length: ${body.length}\r\n` +
      `Access-Control-Allow-Origin: *\r\n` +
      `Connection: close\r\n\r\n`;
    const hb: Uint8Array = this.encode(head);
    const out: Uint8Array = new Uint8Array(hb.length + body.length);
    out.set(hb, 0);
    out.set(body, hb.length);
    client.send({ data: out.buffer as ArrayBuffer }).then(() => {
      try {
        client.close();
      } catch (e) {
        // ignore
      }
    }).catch(() => {});
  }

  private encode(s: string): Uint8Array {
    const out: Uint8Array = new Uint8Array(s.length);
    for (let i = 0; i < s.length; i++) {
      out[i] = s.charCodeAt(i) & 0xff;
    }
    return out;
  }

  private ascii(data: Uint8Array, len: number): string {
    let s: string = '';
    for (let i = 0; i < len; i++) {
      s += String.fromCharCode(data[i]);
    }
    return s;
  }

  utf8(data: Uint8Array): string {
    let s: string = '';
    let i: number = 0;
    while (i < data.length) {
      const c: number = data[i];
      if (c < 0x80) {
        s += String.fromCharCode(c);
        i += 1;
      } else if (c < 0xe0 && i + 1 < data.length) {
        s += String.fromCharCode(((c & 0x1f) << 6) | (data[i + 1] & 0x3f));
        i += 2;
      } else if (c < 0xf0 && i + 2 < data.length) {
        s += String.fromCharCode(((c & 0x0f) << 12) | ((data[i + 1] & 0x3f) << 6) |
          (data[i + 2] & 0x3f));
        i += 3;
      } else if (i + 3 < data.length) {
        let cp: number = ((c & 0x07) << 18) | ((data[i + 1] & 0x3f) << 12) |
          ((data[i + 2] & 0x3f) << 6) | (data[i + 3] & 0x3f);
        cp -= 0x10000;
        s += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 0x3ff));
        i += 4;
      } else {
        break;
      }
    }
    return s;
  }

  private decodeHeader(v: string): string {
    try {
      return decodeURIComponent(v);
    } catch (e) {
      return v;
    }
  }
}
