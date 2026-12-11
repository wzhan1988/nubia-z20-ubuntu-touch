/**
 * 主动访问对端：配对、发文本、发文件、反向配对。
 */
import { http } from '@kit.NetworkKit';
import { Store } from './Store';
import { PeerInfo, Msg, nowMs, randHex, WirePairReq, WireTextReq, WirePeer } from './Protocol';

export class ApiResult {
  code: number = 0;
  body: string = '';
  ok: boolean = false;
}

export class PairResult {
  ok: boolean = false;
  err: string = '';
  peerName: string = '';
}

interface PairReply {
  ok?: boolean;
  token?: string;
  err?: string;
  me?: MeReply;
}

interface MeReply {
  id?: string;
  name?: string;
  plat?: string;
}

interface OkReply {
  ok?: boolean;
  seq?: number;
  err?: string;
}

function peerHeaders(token: string): Record<string, string> {
  const h: Record<string, string> = {};
  h['X-LS-Id'] = Store.i.id;
  h['X-LS-Name'] = encodeURIComponent(Store.i.name);
  if (token.length > 0) {
    h['X-Token'] = token;
  }
  return h;
}

function baseUrl(p: PeerInfo): string {
  return `http://${p.ip}:${p.port}`;
}

async function postJson(url: string, json: string, token: string): Promise<ApiResult> {
  const cli = http.createHttp();
  const h: Record<string, string> = peerHeaders(token);
  h['Content-Type'] = 'application/json';
  const opts: http.HttpRequestOptions = {
    method: http.RequestMethod.POST,
    header: h,
    extraData: json,
    connectTimeout: 8000,
    readTimeout: 25000,
    expectDataType: http.HttpDataType.STRING
  };
  const r: ApiResult = new ApiResult();
  try {
    const resp = await cli.request(url, opts);
    r.code = resp.responseCode;
    r.body = String(resp.result ?? '');
  } catch (e) {
    r.code = -1;
    r.body = '';
  } finally {
    cli.destroy();
  }
  return r;
}

async function postBinary(url: string, data: ArrayBuffer, mime: string,
                          token: string): Promise<ApiResult> {
  const cli = http.createHttp();
  const h: Record<string, string> = peerHeaders(token);
  h['Content-Type'] = mime;
  const opts: http.HttpRequestOptions = {
    method: http.RequestMethod.POST,
    header: h,
    extraData: data,
    connectTimeout: 8000,
    readTimeout: 120000,
    expectDataType: http.HttpDataType.STRING
  };
  const r: ApiResult = new ApiResult();
  try {
    const resp = await cli.request(url, opts);
    r.code = resp.responseCode;
    r.body = String(resp.result ?? '');
  } catch (e) {
    r.code = -1;
    r.body = '';
  } finally {
    cli.destroy();
  }
  return r;
}

function parseOk(body: string): boolean {
  try {
    const d: OkReply = JSON.parse(body) as OkReply;
    return d.ok === true;
  } catch (e) {
    return false;
  }
}

/** 主动配对：拿对方配对码换 token；同时把自己的配对码带过去，让对方反向配对。 */
export async function pairPeer(peerId: string, pin: string): Promise<PairResult> {
  const res: PairResult = new PairResult();
  const p: PeerInfo | undefined = Store.i.getPeer(peerId);
  if (p === undefined) {
    res.err = 'nodev';
    return res;
  }
  const from: WirePeer = {
    id: Store.i.id,
    name: Store.i.name,
    plat: 'harmony',
    port: Store.i.port
  };
  const req: WirePairReq = { pin: pin, back: Store.i.pin, from: from };
  const body: string = JSON.stringify(req);
  const r: ApiResult = await postJson(`${baseUrl(p)}/api/pair`, body, '');
  if (r.code !== 200) {
    res.err = `unreachable ${r.code}`;
    return res;
  }
  try {
    const d: PairReply = JSON.parse(r.body) as PairReply;
    if (d.ok === true && d.token !== undefined) {
      p.token = d.token;
      Store.i.saveState();
      res.ok = true;
      res.peerName = p.name;
      return res;
    }
    res.err = d.err ?? 'badpin';
    return res;
  } catch (e) {
    res.err = 'badjson';
    return res;
  }
}

/** 对端主动配对成功后，反向换一次 token，双方才能互相发。 */
export async function reversePair(peerId: string, backPin: string): Promise<boolean> {
  const p: PeerInfo | undefined = Store.i.getPeer(peerId);
  if (p === undefined) {
    return false;
  }
  const from2: WirePeer = {
    id: Store.i.id,
    name: Store.i.name,
    plat: 'harmony',
    port: Store.i.port
  };
  const req2: WirePairReq = { pin: backPin, back: '', from: from2 };
  const body: string = JSON.stringify(req2);
  const r: ApiResult = await postJson(`${baseUrl(p)}/api/pair`, body, '');
  if (r.code !== 200) {
    return false;
  }
  try {
    const d: PairReply = JSON.parse(r.body) as PairReply;
    if (d.ok === true && d.token !== undefined) {
      p.token = d.token;
      Store.i.saveState();
      return true;
    }
  } catch (e) {
    return false;
  }
  return false;
}

export class SendResult {
  ok: boolean = false;
  err: string = '';
  seq: number = 0;
}

export async function sendText(peerId: string, text: string): Promise<SendResult> {
  const res: SendResult = new SendResult();
  const p: PeerInfo | undefined = Store.i.getPeer(peerId);
  if (p === undefined || p.token.length === 0) {
    res.err = 'notpaired';
    return res;
  }
  const mid: string = randHex(16);
  const m: Msg = new Msg();
  m.mid = mid;
  m.dir = 'out';
  m.kind = 'text';
  m.text = text;
  m.peerId = p.id;
  m.peerName = p.name;
  m.ts = nowMs();
  m.state = 'pending';
  const saved: Msg = Store.i.append(m);
  const from: WirePeer = {
    id: Store.i.id,
    name: Store.i.name,
    plat: 'harmony',
    port: Store.i.port
  };
  const req: WireTextReq = { mid: mid, text: text, ts: saved.ts, from: from };
  const body: string = JSON.stringify(req);
  const r: ApiResult = await postJson(`${baseUrl(p)}/api/text`, body, p.token);
  if (r.code === 200 && parseOk(r.body)) {
    Store.i.updateState(saved.seq, 'ok');
    res.ok = true;
    res.seq = saved.seq;
  } else {
    Store.i.updateState(saved.seq, 'failed');
    res.err = `HTTP ${r.code}`;
  }
  return res;
}

export async function sendFile(peerId: string, path: string, name: string,
                               mime: string): Promise<SendResult> {
  const res: SendResult = new SendResult();
  const p: PeerInfo | undefined = Store.i.getPeer(peerId);
  if (p === undefined || p.token.length === 0) {
    res.err = 'notpaired';
    return res;
  }
  let data: ArrayBuffer;
  let size: number = 0;
  try {
    const st = Store.i.readBytes(path);
    data = st;
    size = st.byteLength;
  } catch (e) {
    res.err = 'readfail';
    return res;
  }
  const mid: string = randHex(16);
  const m: Msg = new Msg();
  m.mid = mid;
  m.dir = 'out';
  m.kind = 'file';
  m.fname = name;
  m.fsize = size;
  m.fmime = mime;
  m.fpath = path;
  m.peerId = p.id;
  m.peerName = p.name;
  m.ts = nowMs();
  m.state = 'pending';
  const saved: Msg = Store.i.append(m);
  const q: string = `?mid=${mid}&name=${encodeURIComponent(name)}&mime=${encodeURIComponent(mime)}`;
  const r: ApiResult = await postBinary(`${baseUrl(p)}/api/file${q}`, data, mime, p.token);
  if (r.code === 200 && parseOk(r.body)) {
    Store.i.updateState(saved.seq, 'ok');
    res.ok = true;
    res.seq = saved.seq;
  } else {
    Store.i.updateState(saved.seq, 'failed');
    res.err = `HTTP ${r.code}`;
  }
  return res;
}
