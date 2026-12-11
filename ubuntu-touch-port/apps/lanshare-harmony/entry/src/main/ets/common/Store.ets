/**
 * 本地存储：state.json（设备身份/配对码/token/对端）+ messages.jsonl（收发记录）
 * 文件都在应用沙箱 filesDir 下，卸载即清空。
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { PeerInfo, Msg, nowMs, randHex, randPin, MeInfo, safeName } from './Protocol';

class StateDoc {
  id: string = '';
  name: string = '';
  pin: string = '';
  tokens: string[] = [];
  peers: PeerInfo[] = [];
  port: number = 0;
}

interface MsgJson {
  mid?: string;
  seq?: number;
  dir?: string;
  kind?: string;
  text?: string;
  file?: FileJson;
  peer?: PeerJson;
  // 兼容扁平写法（本端 toJson 落盘用的就是扁平字段）
  fname?: string;
  fsize?: number;
  fmime?: string;
  fpath?: string;
  peerId?: string;
  peerName?: string;
  ts?: number;
  state?: string;
}

interface FileJson {
  name?: string;
  size?: number;
  mime?: string;
  path?: string;
}

interface PeerJson {
  id?: string;
  name?: string;
}

export class Store {
  static i: Store = new Store();

  dir: string = '';
  stateFile: string = '';
  msgFile: string = '';
  inbox: string = '';

  id: string = '';
  name: string = 'HarmonyOS 设备';
  pin: string = '';
  port: number = 0;
  tokens: string[] = [];
  peers: PeerInfo[] = [];
  msgs: Msg[] = [];
  seq: number = 0;

  init(dir: string): void {
    if (this.dir === dir) {
      return;
    }
    this.dir = dir;
    this.stateFile = `${dir}/state.json`;
    this.msgFile = `${dir}/messages.jsonl`;
    this.inbox = `${dir}/inbox`;
    try {
      fs.mkdirSync(this.inbox);
    } catch (e) {
      // 已存在
    }
    this.loadState();
    this.loadMsgs();
  }

  private loadState(): void {
    let text: string = '';
    try {
      text = fs.readTextSync(this.stateFile);
    } catch (e) {
      text = '';
    }
    if (text.length > 0) {
      try {
        const d: StateDoc = JSON.parse(text) as StateDoc;
        this.id = d.id ?? '';
        this.name = d.name ?? '';
        this.pin = d.pin ?? '';
        this.tokens = d.tokens ?? [];
        this.peers = d.peers ?? [];
        this.port = d.port ?? 0;
      } catch (e) {
        // 损坏则重建
      }
    }
    if (this.id.length === 0) {
      this.id = randHex(16);
    }
    if (this.pin.length !== 4) {
      this.pin = randPin();
    }
    if (this.name.length === 0) {
      this.name = 'HarmonyOS 设备';
    }
    this.saveState();
  }

  saveState(): void {
    const doc: StateDoc = new StateDoc();
    doc.id = this.id;
    doc.name = this.name;
    doc.pin = this.pin;
    doc.tokens = this.tokens;
    doc.peers = this.peers;
    doc.port = this.port;
    this.writeText(this.stateFile, JSON.stringify(doc));
  }

  private loadMsgs(): void {
    let text: string = '';
    try {
      text = fs.readTextSync(this.msgFile);
    } catch (e) {
      text = '';
    }
    this.msgs = [];
    this.seq = 0;
    if (text.length === 0) {
      return;
    }
    const lines: string[] = text.split('\n');
    for (let i = 0; i < lines.length; i++) {
      const line: string = lines[i].trim();
      if (line.length === 0) {
        continue;
      }
      try {
        const m: Msg = this.fromJson(line);
        if (m.mid.length > 0) {
          this.msgs.push(m);
        }
      } catch (e) {
        // 跳过坏行
      }
    }
    if (this.msgs.length > 0) {
      this.seq = this.msgs[this.msgs.length - 1].seq;
    }
  }

  private fromJson(line: string): Msg {
    const o: MsgJson = JSON.parse(line) as MsgJson;
    const m: Msg = new Msg();
    m.mid = o.mid ?? '';
    m.seq = o.seq ?? 0;
    m.dir = o.dir ?? 'in';
    m.kind = o.kind ?? 'text';
    m.text = o.text ?? '';
    m.ts = o.ts ?? nowMs();
    m.state = o.state ?? 'ok';
    // 两种写法都可能存在：先取扁平字段，缺失再取嵌套结构
    if (o.fname !== undefined) {
      m.fname = o.fname;
    } else if (o.file !== undefined) {
      m.fname = o.file.name ?? '';
    }
    if (o.fsize !== undefined) {
      m.fsize = o.fsize;
    } else if (o.file !== undefined) {
      m.fsize = o.file.size ?? 0;
    }
    if (o.fmime !== undefined) {
      m.fmime = o.fmime;
    } else if (o.file !== undefined) {
      m.fmime = o.file.mime ?? '';
    }
    if (o.fpath !== undefined) {
      m.fpath = o.fpath;
    } else if (o.file !== undefined) {
      m.fpath = o.file.path ?? '';
    }
    if (o.peerId !== undefined) {
      m.peerId = o.peerId;
    } else if (o.peer !== undefined) {
      m.peerId = o.peer.id ?? '';
    }
    if (o.peerName !== undefined) {
      m.peerName = o.peerName;
    } else if (o.peer !== undefined) {
      m.peerName = o.peer.name ?? '';
    }
    return m;
  }

  append(m: Msg): Msg {
    this.seq += 1;
    m.seq = this.seq;
    if (m.ts <= 0) {
      m.ts = nowMs();
    }
    this.msgs.push(m);
    try {
      const f = fs.openSync(this.msgFile, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.APPEND);
      fs.writeSync(f.fd, `${JSON.stringify(m)}\n`);
      fs.closeSync(f);
    } catch (e) {
      // 写失败不影响内存态
    }
    return m;
  }

  updateState(seq: number, state: string): void {
    for (let i = 0; i < this.msgs.length; i++) {
      if (this.msgs[i].seq === seq) {
        this.msgs[i].state = state;
        return;
      }
    }
  }

  find(mid: string): Msg | undefined {
    for (let i = 0; i < this.msgs.length; i++) {
      if (this.msgs[i].mid === mid) {
        return this.msgs[i];
      }
    }
    return undefined;
  }

  getPeer(id: string): PeerInfo | undefined {
    for (let i = 0; i < this.peers.length; i++) {
      if (this.peers[i].id === id) {
        return this.peers[i];
      }
    }
    return undefined;
  }

  touchPeer(id: string, pname: string, plat: string, ip: string, port: number): PeerInfo {
    let p: PeerInfo | undefined = this.getPeer(id);
    if (p === undefined) {
      p = {
        id: id,
        name: pname,
        plat: plat,
        ip: ip,
        port: port,
        lastSeen: nowMs(),
        token: ''
      } as PeerInfo;
      this.peers.push(p);
    } else {
      if (pname.length > 0) {
        p.name = pname;
      }
      if (plat.length > 0 && plat !== '?') {
        p.plat = plat;
      }
      if (ip.length > 0) {
        p.ip = ip;
      }
      if (port > 0) {
        p.port = port;
      }
      p.lastSeen = nowMs();
    }
    this.saveState();
    return p;
  }

  me(): MeInfo {
    return {
      id: this.id,
      name: this.name,
      pin: this.pin,
      port: this.port,
      ip: '',
      inbox: this.inbox
    } as MeInfo;
  }

  clearMsgs(): void {
    this.msgs = [];
    this.seq = 0;
    this.writeText(this.msgFile, '');
  }

  writeText(path: string, text: string): void {
    try {
      const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE |
        fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, text);
      fs.closeSync(f);
    } catch (e) {
      // ignore
    }
  }

  writeBytes(path: string, data: ArrayBuffer): void {
    const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE |
      fs.OpenMode.TRUNC);
    fs.writeSync(f.fd, data);
    fs.closeSync(f);
  }

  readBytes(path: string): ArrayBuffer {
    const st = fs.statSync(path);
    const buf: ArrayBuffer = new ArrayBuffer(st.size);
    const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
    fs.readSync(f.fd, buf);
    fs.closeSync(f);
    return buf;
  }

  uniquePath(name: string): string {
    const clean: string = safeName(name);
    let path: string = `${this.inbox}/${clean}`;
    let i: number = 1;
    const dot: number = clean.lastIndexOf('.');
    const base: string = dot > 0 ? clean.substring(0, dot) : clean;
    const ext: string = dot > 0 ? clean.substring(dot) : '';
    while (fs.accessSync(path)) {
      path = `${this.inbox}/${base} (${i})${ext}`;
      i += 1;
    }
    return path;
  }
}
