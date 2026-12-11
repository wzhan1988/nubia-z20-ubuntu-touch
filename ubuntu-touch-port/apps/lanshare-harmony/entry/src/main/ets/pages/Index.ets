/**
 * 互传 —— 鸿蒙端主界面
 * 设备列表 / 会话 / 设置 三页，风格与 Ubuntu Touch 端一致（Lomiri 紫 + 白卡片）。
 */
import { common } from '@kit.AbilityKit';
import { KeyboardAvoidMode, window } from '@kit.ArkUI';
import { picker, fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { image } from '@kit.ImageKit';
import { Store } from '../common/Store';
import { LanServer } from '../common/LanServer';
import { pairPeer, sendFile, sendText, PairResult, SendResult } from '../common/PeerApi';
import { PeerInfo, Msg, MeInfo, fmtSize, fmtTime, fileExt, extColor, APP_VERSION } from '../common/Protocol';

const BRAND: string = '#772953';
const BRAND_DARK: string = '#5D1F42';
const BG: string = '#F5F2F7';
const CARD: string = '#FFFFFF';
const TEXT: string = '#161616';
const SUB: string = '#6D6870';
const LINE: string = '#E6E1E8';
const OK: string = '#3A8A3F';

@Entry
@Component
struct Index {
  @State page: string = 'devices';
  @State prevPage: string = 'devices';
  @State me: MeInfo = Store.i.me();
  @State peers: PeerInfo[] = [];
  @State msgs: Msg[] = [];
  @State chatPeerId: string = '';
  @State toastText: string = '';
  @State pairOpen: boolean = false;
  @State pairPeerId: string = '';
  @State pairPeerName: string = '';
  @State pinDraft: string = '';
  @State pairBusy: boolean = false;
  @State inputText: string = '';
  @State previewUri: string = '';
  @State previewName: string = '';
  @State nameDraft: string = '';
  @State myPinDraft: string = '';
  @State busy: boolean = false;
  @State tick: number = 0;
  // 系统手势条实际高度（vp）：输入栏底部留白按它来算，写死会显得悬空
  @State navInset: number = 0;
  // 图片消息按原始宽高比排版（固定方形容器会让宽图上下留一圈灰边）
  @State ratioTick: number = 0;
  private ratios: Map<string, number> = new Map<string, number>();
  private ratioPending: Set<string> = new Set<string>();
  private timer: number = -1;
  private scroller: Scroller = new Scroller();
  private lastMsgCount: number = 0;
  // 用户上翻看历史时不要抢着滚到底
  private stickBottom: boolean = true;

  aboutToAppear(): void {
    // 键盘弹出时压缩布局（而不是整体上移），否则顶栏会被推出屏幕
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    const ctx = getContext(this) as common.UIAbilityContext;
    Store.i.init(ctx.filesDir);

    // 读真实手势条高度，让底部留白与系统保持一致（原先写死 30，视觉上明显悬空）
    window.getLastWindow(ctx).then((w: window.Window) => {
      const nav: window.AvoidArea = w.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      this.navInset = this.getUIContext().px2vp(nav.bottomRect.height);
    }).catch(() => {
      this.navInset = 0;
    });
    this.nameDraft = Store.i.name;
    this.myPinDraft = Store.i.pin;
    LanServer.i.onChange = (): void => {
      this.sync();
    };
    this.sync();
    this.timer = setInterval((): void => {
      this.tick += 1;
      this.sync();
    }, 1500);
  }

  aboutToDisappear(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
    }
  }

  private autoScroll(): void {
    if (!this.stickBottom) {
      return;
    }
    setTimeout((): void => {
      try {
        this.scroller.scrollEdge(Edge.Bottom);
      } catch (e) {
      }
    }, 60);
  }

  private sync(): void {
    const prevCount: number = this.msgs.length;
    const curCount: number = Store.i.msgs.length;
    this.peers = Store.i.peers.map((p: PeerInfo): PeerInfo => {
      const c: PeerInfo = {
        id: p.id,
        name: p.name,
        plat: p.plat,
        ip: p.ip,
        port: p.port,
        lastSeen: p.lastSeen,
        token: p.token
      };
      return c;
    });
    this.msgs = Store.i.msgs.map((m: Msg): Msg => {
      const c: Msg = new Msg();
      c.mid = m.mid;
      c.seq = m.seq;
      c.dir = m.dir;
      c.kind = m.kind;
      c.text = m.text;
      c.fname = m.fname;
      c.fsize = m.fsize;
      c.fmime = m.fmime;
      c.fpath = m.fpath;
      c.peerId = m.peerId;
      c.peerName = m.peerName;
      c.ts = m.ts;
      c.state = m.state;
      return c;
    });
    this.me = Store.i.me();
    // 有新消息时贴到底部（用户上翻历史时不打扰：只在条数变化时滚动）
    if (curCount !== prevCount && this.page === 'chat') {
      this.stickBottom = true;
      this.autoScroll();
    }
  }

  private showToast(t: string): void {
    this.toastText = t;
    setTimeout((): void => {
      this.toastText = '';
    }, 2200);
  }

  private go(p: string): void {
    this.prevPage = this.page;
    this.page = p;
    if (p === 'chat') {
      // 刚进会话必须落到最新一条（此时 onScrollIndex 还没跑，stickBottom 可能是 false）
      this.stickBottom = true;
      this.autoScroll();
      setTimeout((): void => this.autoScroll(), 220);
    }
  }

  private back(): void {
    if (this.page === 'settings') {
      this.page = this.prevPage;
    } else {
      this.page = 'devices';
      this.chatPeerId = '';
    }
  }

  private peerOf(id: string): PeerInfo | null {
    for (let i = 0; i < Store.i.peers.length; i++) {
      if (Store.i.peers[i].id === id) {
        return Store.i.peers[i];
      }
    }
    return null;
  }

  private seenText(p: PeerInfo): string {
    const sec: number = Math.max(0, Math.round((new Date().getTime() - p.lastSeen) / 1000));
    if (sec < 8) {
      return '在线';
    }
    if (sec < 90) {
      return `${sec} 秒前`;
    }
    if (sec < 5400) {
      return `${Math.round(sec / 60)} 分钟前`;
    }
    return `${Math.round(sec / 3600)} 小时前`;
  }

  private chatMsgs(): Msg[] {
    return this.msgs.filter((m: Msg): boolean => m.peerId === this.chatPeerId);
  }

  private isImage(m: Msg): boolean {
    return m.kind === 'file' && m.fmime.indexOf('image/') === 0;
  }

  private ratioOf(m: Msg): number {
    // 读 ratioTick 让 ArkUI 建立依赖，异步取到尺寸后触发重绘
    const tick: number = this.ratioTick;
    const key: string = m.mid.length > 0 ? m.mid : m.fpath;
    const hit: number | undefined = this.ratios.get(key);
    if (hit !== undefined) {
      return hit;
    }
    if (!this.ratioPending.has(key) && tick >= 0) {
      this.ratioPending.add(key);
      try {
        // createImageSource 对非法路径会返回 undefined，直接 .then 会崩（TypeError）
        const src: image.ImageSource | undefined = image.createImageSource(m.fpath);
        if (src === undefined) {
          this.ratios.set(key, 1.6);
        } else {
          src.getImageInfo().then((info: image.ImageInfo) => {
            if (info.size.width > 0 && info.size.height > 0) {
              this.ratios.set(key, info.size.width / info.size.height);
            } else {
              this.ratios.set(key, 1.6);
            }
            this.ratioTick += 1;
            this.autoScroll();
          }).catch(() => {
            this.ratios.set(key, 1.6);
            this.ratioTick += 1;
            this.autoScroll();
          });
        }
      } catch (e) {
        this.ratios.set(key, 1.6);
      }
    }
    return 1.6;
  }

  private imgWidth(m: Msg): number {
    const r: number = this.ratioOf(m);
    const w: number = Math.min(200, 260 * r);
    return r > 0 ? w : 200;
  }

  private imgHeight(m: Msg): number {
    const r: number = this.ratioOf(m);
    return r > 0 ? this.imgWidth(m) / r : 200;
  }

  private uriOf(path: string): string {
    if (path.length === 0) {
      return '';
    }
    try {
      return fileUri.getUriFromPath(path);
    } catch (e) {
      return `file://${path}`;
    }
  }

  // ------------------------------------------------------------ UI

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Column() {
        Blank().height(52)
        if (this.page === 'devices') {
          this.devicesView()
        } else if (this.page === 'chat') {
          this.chatView()
        } else {
          this.settingsView()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(BG)

      // 顶栏固定在最上层，键盘弹出/窗口 resize 时不会被内容顶掉
      this.header()

      if (this.pairOpen) {
        this.pairOverlay()
      }
      if (this.previewUri.length > 0) {
        this.previewOverlay()
      }
      if (this.toastText.length > 0) {
        Column() {
          Text(this.toastText)
            .fontSize(13)
            .fontColor(Color.White)
            .padding({ left: 16, right: 16, top: 10, bottom: 10 })
            .backgroundColor('#E6161616')
            .borderRadius(20)
            .margin({ bottom: 90 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.End)
        .hitTestBehavior(HitTestMode.Transparent)
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  header() {
    Row() {
      if (this.page !== 'devices') {
        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(22)
            .fontColor([Color.White])
        }
        .width(40)
        .height(52)
        .onClick((): void => this.back())
      } else {
        Blank().width(8)
      }
      Text(this.titleText())
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(Color.White)
        .layoutWeight(1)
        .textAlign(TextAlign.Center)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.page !== 'settings') {
        Stack() {
          SymbolGlyph($r('sys.symbol.gearshape'))
            .fontSize(20)
            .fontColor([Color.White])
        }
        .width(40)
        .height(52)
        .onClick((): void => this.go('settings'))
      } else {
        Blank().width(8)
      }
    }
    .width('100%')
    .height(52)
    .backgroundColor(BRAND)
  }

  private titleText(): string {
    if (this.page === 'settings') {
      return '设置';
    }
    if (this.page === 'chat') {
      const p: PeerInfo | null = this.peerOf(this.chatPeerId);
      return p === null ? '会话' : p.name;
    }
    return '互传';
  }

  // ------------------------------------------------------------ 设备页

  @Builder
  devicesView() {
    Scroll() {
      Column({ space: 12 }) {
        this.myCard()
        Row({ space: 6 }) {
          Text('附近的设备')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(TEXT)
          Text(this.peers.length > 0 ? `· ${this.peers.length}` : '')
            .fontSize(12)
            .fontColor(SUB)
        }
        .width('100%')
        .padding({ top: 4 })

        if (this.peers.length === 0) {
          Column({ space: 8 }) {
            Text('📡').fontSize(40)
            Text('正在寻找同一局域网内的设备').fontSize(13).fontColor(SUB)
            Text('请让 Ubuntu Touch 手机也打开「互传」并连接同一个 WiFi')
              .fontSize(11)
              .fontColor('#9D949D')
              .textAlign(TextAlign.Center)
          }
          .width('100%')
          .padding({ top: 60, bottom: 60 })
        }

        ForEach(this.peers, (p: PeerInfo): void => {
          this.deviceRow(p)
        }, (p: PeerInfo): string => p.id)

        Blank().height(20)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14 })
    }
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }

  @Builder
  myCard() {
    Column({ space: 10 }) {
      Row({ space: 12 }) {
        Stack() {
          Circle({ width: 46, height: 46 }).fill(BRAND)
          Text(this.me.name.length > 0 ? this.me.name.substring(0, 1) : '我')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
        }
        Column({ space: 3 }) {
          Text(this.me.name.length > 0 ? this.me.name : '我的设备')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(TEXT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`${LanServer.i.ip.length > 0 ? LanServer.i.ip : '0.0.0.0'} · 端口 ${this.me.port}`)
            .fontSize(12)
            .fontColor(SUB)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')

      Divider().color(LINE)

      Row({ space: 8 }) {
        Column({ space: 3 }) {
          Text('我的配对码').fontSize(12).fontColor(SUB)
          Text('对方连接本机时输入这 4 位数字').fontSize(12).fontColor(TEXT)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(this.me.pin)
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(BRAND)
          .letterSpacing(3)
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .backgroundColor('#F3EAF3')
          .borderRadius(8)
          .border({ width: 1, color: '#DCC9DC' })
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(CARD)
    .borderRadius(14)
    .border({ width: 1, color: LINE })
  }

  @Builder
  deviceRow(p: PeerInfo) {
    Row({ space: 12 }) {
      Stack() {
        Circle({ width: 40, height: 40 })
          .fill(p.plat === 'harmony' ? '#1A6EE0' : '#E95420')
        Text(p.plat === 'harmony' ? '鸿' : 'U')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(Color.White)
      }
      Column({ space: 3 }) {
        Text(p.name)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 6 }) {
          Text(p.plat === 'harmony' ? 'HarmonyOS' : 'Ubuntu Touch')
            .fontSize(11)
            .fontColor(SUB)
          Text('·').fontSize(11).fontColor('#C3BEC4')
          Text(this.seenText(p))
            .fontSize(11)
            .fontColor(this.seenText(p) === '在线' ? OK : '#A09AA1')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Text(p.token.length > 0 ? '已配对' : '配对')
        .fontSize(11)
        .fontColor(p.token.length > 0 ? OK : '#B2610A')
        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
        .backgroundColor(p.token.length > 0 ? '#EAF4EA' : '#FFF2E6')
        .borderRadius(12)
    }
    .width('100%')
    .padding(14)
    .backgroundColor(CARD)
    .borderRadius(14)
    .border({ width: 1, color: LINE })
    .onClick((): void => {
      this.chatPeerId = p.id;
      if (p.token.length > 0) {
        this.go('chat');
      } else {
        this.pairPeerId = p.id;
        this.pairPeerName = p.name;
        this.pinDraft = '';
        this.pairOpen = true;
      }
    })
  }

  // ------------------------------------------------------------ 会话页

  @Builder
  chatView() {
    Column() {
      Stack() {
        List({ space: 10, scroller: this.scroller }) {
          ForEach(this.chatMsgs(), (m: Msg): void => {
            ListItem() {
              this.bubble(m)
            }
          }, (m: Msg): string => `${m.seq}_${m.state}`)
        }
        .width('100%')
        .height('100%')
        .padding({ left: 12, right: 12, top: 10, bottom: 6 })
        .scrollBar(BarState.Off)
        .onScrollIndex((start: number, end: number): void => {
          this.stickBottom = end >= this.chatMsgs().length - 1;
        })

        // 空会话占位，避免一整片空白
        if (this.chatMsgs().length === 0) {
          Column({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.message'))
              .fontSize(44)
              .fontColor(['#D8CFDB'])
            Text('还没有消息')
              .fontSize(15)
              .fontColor(SUB)
            Text('发条文字，或点左下角传个文件')
              .fontSize(12)
              .fontColor('#9E98A1')
          }
          .alignItems(HorizontalAlign.Center)
        }
      }
      .layoutWeight(1)
      .width('100%')

      this.composer()
    }
    .layoutWeight(1)
    .width('100%')
  }

  @Builder
  bubble(m: Msg) {
    Row() {
      Column({ space: 4 }) {
        if (m.kind === 'text') {
          Text(m.text)
            .fontSize(15)
            .fontColor(m.dir === 'out' ? Color.White : TEXT)
            .padding({ left: 13, right: 13, top: 9, bottom: 9 })
            .backgroundColor(m.dir === 'out' ? BRAND : CARD)
            .borderRadius(15)
            .border({ width: m.dir === 'out' ? 0 : 1, color: LINE })
            .constraintSize({ maxWidth: '74%' })
            .copyOption(CopyOptions.LocalDevice)
        } else if (this.isImage(m)) {
          // 不写死 190x190：容器按图片原始比例收缩，避免竖图/宽图四周留一圈灰底
          Image(this.uriOf(m.fpath))
            .width(this.imgWidth(m))
            .height(this.imgHeight(m))
            .objectFit(ImageFit.Contain)
            .borderRadius(14)
            .backgroundColor('#EEE9EF')
            .onClick((): void => {
              this.previewUri = this.uriOf(m.fpath);
              this.previewName = m.fname;
            })
        } else {
          Row({ space: 10 }) {
            Text(fileExt(m.fname))
              .fontSize(10)
              .fontWeight(FontWeight.Bold)
              .fontColor(m.dir === 'out' ? Color.White : extColor(m.fname))
              .width(36)
              .height(42)
              .textAlign(TextAlign.Center)
              .backgroundColor(m.dir === 'out' ? '#33FFFFFF' : '#F1ECF2')
              .borderRadius(6)
            Column({ space: 3 }) {
              Text(m.fname)
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor(m.dir === 'out' ? Color.White : TEXT)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width(150)
              Text(`${fmtSize(m.fsize)}${m.state === 'pending' ? ' · 发送中…' : m.state === 'failed' ? ' · 发送失败' : ''}`)
                .fontSize(11)
                .fontColor(m.dir === 'out' ? '#E8D3E2' : SUB)
            }
            .alignItems(HorizontalAlign.Start)
          }
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .backgroundColor(m.dir === 'out' ? BRAND : CARD)
          .borderRadius(13)
          .border({ width: m.dir === 'out' ? 0 : 1, color: LINE })
          .onClick((): void => {
            this.showToast(m.fpath);
          })
        }

        Text(`${fmtTime(m.ts)}${m.state === 'failed' ? ' · 未送达' : ''}`)
          .fontSize(10)
          .fontColor(m.state === 'failed' ? '#C7162B' : '#A8A2AA')
      }
      .alignItems(m.dir === 'out' ? HorizontalAlign.End : HorizontalAlign.Start)
    }
    .width('100%')
    .justifyContent(m.dir === 'out' ? FlexAlign.End : FlexAlign.Start)
  }

  @Builder
  composer() {
    Row({ space: 8 }) {
      // 图片 / 附件 / 发送 一律用系统矢量符号，颜色统一品牌紫（emoji 是彩色位图，观感脏）
      Stack() {
        SymbolGlyph($r('sys.symbol.ohos_photo'))
          .fontSize(21)
          .fontColor([BRAND])
      }
      .width(40)
      .height(40)
      .backgroundColor('#F4EEF5')
      .borderRadius(20)
      .stateStyles({
        normal: { .backgroundColor('#F4EEF5') },
        pressed: { .backgroundColor('#E7DEEC') }
      })
      .onClick((): void => {
        this.pickImage();
      })

      Stack() {
        SymbolGlyph($r('sys.symbol.paperclip'))
          .fontSize(21)
          .fontColor([BRAND])
      }
      .width(40)
      .height(40)
      .backgroundColor('#F4EEF5')
      .borderRadius(20)
      .stateStyles({
        normal: { .backgroundColor('#F4EEF5') },
        pressed: { .backgroundColor('#E7DEEC') }
      })
      .onClick((): void => {
        this.pickDocument();
      })

      TextInput({ text: this.inputText, placeholder: '发消息…' })
        .layoutWeight(1)
        .height(40)
        .fontSize(15)
        .placeholderColor(SUB)
        .backgroundColor('#F5F3F6')
        .borderRadius(20)
        .onChange((v: string): void => {
          this.inputText = v;
        })
        .onSubmit((): void => {
          this.doSend();
        })

      Stack() {
        SymbolGlyph($r('sys.symbol.arrow_up'))
          .fontSize(20)
          .fontColor([this.inputText.trim().length > 0 ? Color.White : '#8E8790'])
      }
      .width(40)
      .height(40)
      .backgroundColor(this.inputText.trim().length > 0 ? BRAND : '#E9E4EA')
      .borderRadius(20)
      .onClick((): void => {
        this.doSend();
      })
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 8, bottom: 4 })
    .backgroundColor(CARD)
    .border({ width: { top: 1 }, color: LINE })
    // 白底铺进系统手势区：否则窗口底边以上是栏、以下是系统色，中间会空出突兀的一块
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }

  // ------------------------------------------------------------ 设置页

  @Builder
  settingsView() {
    Scroll() {
      Column({ space: 12 }) {
        Text('本机').fontSize(12).fontWeight(FontWeight.Bold).fontColor(SUB).width('100%')

        Column({ space: 14 }) {
          Column({ space: 6 }) {
            Text('设备名称').fontSize(13).fontColor(TEXT)
            TextInput({ text: this.nameDraft, placeholder: '这台设备在网络里的名字' })
              .height(42)
              .fontSize(14)
              .backgroundColor('#F6F3F7')
              .borderRadius(8)
              .border({ width: 1, color: '#E4DFE6' })
              .onChange((v: string): void => {
                this.nameDraft = v;
              })
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')

          Column({ space: 6 }) {
            Text('配对码（4 位数字，对方首次连接时要输入）')
              .fontSize(13)
              .fontColor(TEXT)
              .width('100%')
            TextInput({ text: this.myPinDraft, placeholder: '4 位数字' })
              .height(42)
              .width(130)
              .type(InputType.Number)
              .maxLength(4)
              .fontSize(20)
              .backgroundColor('#F6F3F7')
              .borderRadius(8)
              .textAlign(TextAlign.Center)
              .onChange((v: string): void => {
                this.myPinDraft = v;
              })
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')

          Text('保存')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .padding({ left: 26, right: 26, top: 10, bottom: 10 })
            .backgroundColor(BRAND)
            .borderRadius(19)
            .onClick((): void => {
              this.saveSettings();
            })
        }
        .width('100%')
        .padding(14)
        .backgroundColor(CARD)
        .borderRadius(14)
        .border({ width: 1, color: LINE })

        Text('传输').fontSize(12).fontWeight(FontWeight.Bold).fontColor(SUB).width('100%')

        Column({ space: 12 }) {
          this.infoRow('收到的文件', this.me.inbox)
          this.infoRow('本机地址', `${LanServer.i.ip.length > 0 ? LanServer.i.ip : '-'} : ${this.me.port}`)
          Divider().color(LINE)
          Text('清空传输记录')
            .fontSize(12)
            .fontColor('#C7162B')
            .padding({ left: 16, right: 16, top: 9, bottom: 9 })
            .backgroundColor('#FDF0F1')
            .borderRadius(18)
            .border({ width: 1, color: '#F3CCD1' })
            .onClick((): void => {
              Store.i.clearMsgs();
              this.sync();
              this.showToast('记录已清空');
            })
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding(14)
        .backgroundColor(CARD)
        .borderRadius(14)
        .border({ width: 1, color: LINE })

        Text(`互传 ${APP_VERSION} · 协议 lanshare v1\n同一 WiFi 下自动发现，无需服务器；文件点对点直传，不经过云端。`)
          .fontSize(11)
          .fontColor('#A8A2AA')
          .width('100%')
          .lineHeight(17)

        Blank().height(20)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14 })
    }
    .layoutWeight(1)
    .scrollBar(BarState.Off)
  }

  @Builder
  infoRow(label: string, value: string) {
    Row({ space: 8 }) {
      Text(label).fontSize(13).fontColor(TEXT).width(80)
      Text(value)
        .fontSize(12)
        .fontColor(SUB)
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
  }

  // ------------------------------------------------------------ 弹层

  @Builder
  pairOverlay() {
    Column() {
      Column({ space: 12 }) {
        Text(`与「${this.pairPeerName}」配对`)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(TEXT)
          .width('100%')
        Text('在对方设备的「互传」首页查看我的配对码，输入下面 4 位数字即可。只需配对一次。')
          .fontSize(12)
          .fontColor(SUB)
          .width('100%')
        TextInput({ text: this.pinDraft, placeholder: '4 位数字' })
          .type(InputType.Number)
          .maxLength(4)
          .height(54)
          .fontSize(22)
          .textAlign(TextAlign.Center)
          .backgroundColor('#F7F3F8')
          .borderRadius(10)
          .onChange((v: string): void => {
            this.pinDraft = v;
          })
        Row({ space: 10 }) {
          Text('取消')
            .fontSize(14)
            .fontColor(TEXT)
            .layoutWeight(1)
            .height(40)
            .textAlign(TextAlign.Center)
            .backgroundColor('#F0EDF1')
            .borderRadius(20)
            .onClick((): void => {
              this.pairOpen = false;
            })
          Text(this.pairBusy ? '配对中…' : '配对')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .layoutWeight(1)
            .height(40)
            .textAlign(TextAlign.Center)
            .backgroundColor(this.pinDraft.length === 4 && !this.pairBusy ? BRAND : '#C9ADBE')
            .borderRadius(20)
            .onClick((): void => {
              this.doPair();
            })
        }
        .width('100%')
      }
      .width('86%')
      .padding(18)
      .backgroundColor(Color.White)
      .borderRadius(16)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#99000000')
  }

  @Builder
  previewOverlay() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Image(this.previewUri)
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Contain)
        .backgroundColor(Color.Black)
        .onClick((): void => {
          this.previewUri = '';
        })
      Text('✕')
        .fontSize(24)
        .fontColor(Color.White)
        .margin({ top: 40, right: 20 })
        .onClick((): void => {
          this.previewUri = '';
        })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
  }

  // ------------------------------------------------------------ 行为

  private doSend(): void {
    const text: string = this.inputText.trim();
    if (text.length === 0) {
      return;
    }
    this.inputText = '';
    sendText(this.chatPeerId, text).then((r: SendResult): void => {
      if (!r.ok) {
        this.showToast(r.err === 'notpaired' ? '请先配对' : '发送失败');
      }
      this.sync();
    });
  }

  private doPair(): void {
    if (this.pinDraft.length !== 4 || this.pairBusy) {
      return;
    }
    this.pairBusy = true;
    pairPeer(this.pairPeerId, this.pinDraft).then((r: PairResult): void => {
      this.pairBusy = false;
      if (r.ok) {
        this.pairOpen = false;
        this.showToast(`已与 ${r.peerName} 配对`);
        this.chatPeerId = this.pairPeerId;
        this.page = 'chat';
      } else {
        this.showToast(r.err === 'badpin' ? '配对码不对' : '配对失败');
      }
      this.sync();
    });
  }

  private saveSettings(): void {
    const name: string = this.nameDraft.trim();
    if (name.length > 0) {
      Store.i.name = name.substring(0, 32);
    }
    const pin: string = this.myPinDraft.trim();
    if (pin.length === 4 && /^[0-9]+$/.test(pin)) {
      Store.i.pin = pin;
    } else if (pin.length > 0) {
      this.showToast('配对码需 4 位数字');
      return;
    }
    Store.i.saveState();
    this.sync();
    this.showToast('已保存');
  }

  private async pickImage(): Promise<void> {
    try {
      const p: photoAccessHelper.PhotoViewPicker = new photoAccessHelper.PhotoViewPicker();
      const res = await p.select({
        MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE,
        maxSelectNumber: 1
      });
      if (res.photoUris.length === 0) {
        return;
      }
      const uri: string = res.photoUris[0];
      const name: string = `IMG_${new Date().getTime()}.jpg`;
      const dest: string = `${Store.i.dir}/outbox/${name}`;
      try {
        fs.mkdirSync(`${Store.i.dir}/outbox`);
      } catch (e) {
      }
      const src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
      const dst = fs.openSync(dest, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE |
        fs.OpenMode.TRUNC);
      fs.copyFileSync(src.fd, dst.fd);
      fs.closeSync(src);
      fs.closeSync(dst);
      this.busy = true;
      const r: SendResult = await sendFile(this.chatPeerId, dest, name, 'image/jpeg');
      this.busy = false;
      if (!r.ok) {
        this.showToast(r.err === 'notpaired' ? '请先配对' : '发送失败');
      }
      this.sync();
    } catch (e) {
      this.showToast('选择图片失败');
    }
  }

  private async pickDocument(): Promise<void> {
    try {
      const p: picker.DocumentViewPicker = new picker.DocumentViewPicker();
      const uris: string[] = await p.select({ maxSelectNumber: 1 });
      if (uris.length === 0) {
        return;
      }
      const uri: string = uris[0];
      let name: string = uri.substring(uri.lastIndexOf('/') + 1);
      try {
        name = decodeURIComponent(name);
      } catch (e) {
      }
      try {
        fs.mkdirSync(`${Store.i.dir}/outbox`);
      } catch (e) {
      }
      const dest: string = `${Store.i.dir}/outbox/${name}`;
      const src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
      const dst = fs.openSync(dest, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE |
        fs.OpenMode.TRUNC);
      fs.copyFileSync(src.fd, dst.fd);
      fs.closeSync(src);
      fs.closeSync(dst);
      this.busy = true;
      const r: SendResult = await sendFile(this.chatPeerId, dest, name, this.mimeOf(name));
      this.busy = false;
      if (!r.ok) {
        this.showToast(r.err === 'notpaired' ? '请先配对' : '发送失败');
      }
      this.sync();
    } catch (e) {
      this.showToast('选择文件失败');
    }
  }

  private mimeOf(name: string): string {
    const e: string = fileExt(name);
    if (e === 'PNG') {
      return 'image/png';
    }
    if (e === 'JPG' || e === 'JPEG') {
      return 'image/jpeg';
    }
    if (e === 'GIF') {
      return 'image/gif';
    }
    if (e === 'PDF') {
      return 'application/pdf';
    }
    if (e === 'TXT') {
      return 'text/plain';
    }
    if (e === 'MP4') {
      return 'video/mp4';
    }
    if (e === 'MP3') {
      return 'audio/mpeg';
    }
    return 'application/octet-stream';
  }
}
