/**
 * 互传（Lanshare）鸿蒙端 —— 协议定义
 * 与 Ubuntu Touch 端 server/app.py 严格对齐，协议版本 v1。
 */

export const PROTO: string = 'lanshare';
export const PROTO_V: number = 1;
export const UDP_PORT: number = 8899;
export const DEFAULT_HTTP_PORT: number = 8899;
export const APP_VERSION: string = '1.0.0';

export interface PeerInfo {
  id: string;
  name: string;
  plat: string;
  ip: string;
  port: number;
  lastSeen: number;
  token: string;
}

export class Msg {
  mid: string = '';
  seq: number = 0;
  dir: string = 'in';
  kind: string = 'text';
  text: string = '';
  fname: string = '';
  fsize: number = 0;
  fmime: string = '';
  fpath: string = '';
  peerId: string = '';
  peerName: string = '';
  ts: number = 0;
  state: string = 'ok';
}

export interface MeInfo {
  id: string;
  name: string;
  pin: string;
  port: number;
  ip: string;
  inbox: string;
}

/** 广播/配对请求里携带的对端信息（wire 层） */
export interface WirePeer {
  id: string;
  name: string;
  plat: string;
  port: number;
}

/** 广播包 */
export interface WireBeacon {
  proto: string;
  v: number;
  id: string;
  name: string;
  plat: string;
  port: number;
}

/** POST /api/pair */
export interface WirePairReq {
  pin: string;
  back: string;
  from: WirePeer;
}

/** POST /api/text */
export interface WireTextReq {
  mid: string;
  text: string;
  ts: number;
  from: WirePeer;
}

/** 配对成功的应答里带的自身信息 */
export interface WireMeMini {
  id: string;
  name: string;
  plat: string;
}

export function nowMs(): number {
  return new Date().getTime();
}

export function randHex(n: number): string {
  const chars: string = '0123456789abcdef';
  let s: string = '';
  for (let i = 0; i < n; i++) {
    s += chars.charAt(Math.floor(Math.random() * 16));
  }
  return s;
}

export function randPin(): string {
  const v: number = Math.floor(Math.random() * 10000);
  return v.toString().padStart(4, '0');
}

/** 站点安全的文件名 */
export function safeName(raw: string): string {
  let name: string = raw;
  const slash: number = Math.max(name.lastIndexOf('/'), name.lastIndexOf('\\'));
  if (slash >= 0) {
    name = name.substring(slash + 1);
  }
  let out: string = '';
  for (let i = 0; i < name.length; i++) {
    const c: string = name.charAt(i);
    if (c === ':' || c === '*' || c === '?' || c === '"' || c === '<' || c === '>' ||
        c === '|' || c === '\n' || c === '\r' || c === '\t') {
      out += '_';
    } else {
      out += c;
    }
  }
  if (out.length === 0) {
    out = 'file';
  }
  return out;
}

export function fileExt(name: string): string {
  const i: number = name.lastIndexOf('.');
  if (i < 0 || i === name.length - 1) {
    return 'FILE';
  }
  let e: string = name.substring(i + 1).toUpperCase();
  if (e.length > 4) {
    e = e.substring(0, 4);
  }
  return e;
}

export function fmtSize(n: number): string {
  if (n < 1024) {
    return `${n} B`;
  }
  if (n < 1048576) {
    return `${(n / 1024).toFixed(0)} KB`;
  }
  if (n < 1073741824) {
    return `${(n / 1048576).toFixed(1)} MB`;
  }
  return `${(n / 1073741824).toFixed(2)} GB`;
}

export function fmtTime(ts: number): string {
  if (ts <= 0) {
    return '';
  }
  const d: Date = new Date(ts);
  const h: number = d.getHours();
  const m: number = d.getMinutes();
  const hs: string = h < 10 ? `0${h}` : `${h}`;
  const ms: string = m < 10 ? `0${m}` : `${m}`;
  return `${hs}:${ms}`;
}

export function extColor(name: string): string {
  const e: string = fileExt(name);
  if (e === 'PNG' || e === 'JPG' || e === 'JPEG' || e === 'GIF' || e === 'WEBP' ||
      e === 'HEIC' || e === 'BMP') {
    return '#2E7D32';
  }
  if (e === 'PDF') {
    return '#C62828';
  }
  if (e === 'TXT' || e === 'MD' || e === 'JSON' || e === 'LOG' || e === 'CSV' || e === 'XML') {
    return '#1565C0';
  }
  if (e === 'ZIP' || e === 'RAR' || e === '7Z' || e === 'TAR' || e === 'GZ' || e === 'APK') {
    return '#EF6C00';
  }
  if (e === 'MP4' || e === 'MOV' || e === 'MKV' || e === 'MP3' || e === 'WAV' ||
      e === 'M4A' || e === 'FLAC') {
    return '#6A1B9A';
  }
  return '#772953';
}
