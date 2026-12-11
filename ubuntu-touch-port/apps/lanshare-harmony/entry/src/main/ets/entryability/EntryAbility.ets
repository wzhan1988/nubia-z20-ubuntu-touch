import { AbilityConstant, UIAbility, Want, wantAgent, WantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Store } from '../common/Store';
import { LanServer } from '../common/LanServer';

const TAG: string = 'Lanshare';
const DOMAIN: number = 0x1001;

export default class EntryAbility extends UIAbility {
  private agent: WantAgent | undefined = undefined;
  private bgTaskOn: boolean = false;

  private async ensureAgent(): Promise<WantAgent> {
    if (this.agent !== undefined) {
      return this.agent;
    }
    const info: wantAgent.WantAgentInfo = {
      wants: [{
        bundleName: 'com.example.lanshare',
        abilityName: 'EntryAbility'
      }],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    this.agent = await wantAgent.getWantAgent(info);
    return this.agent;
  }

  // 数据传输长时任务：不加这个，切后台后进程会被 Freeze（FROZEN_AFTER_ENTER_BG），
  // 对端能连上 TCP 但永远没有响应（CLOSE_WAIT + 超时）。
  // 必须在**前台**申请，放到 onBackground 里申请来不及，进程已被冻结。
  private startBgTask(): void {
    if (this.bgTaskOn) {
      return;
    }
    this.bgTaskOn = true;
    this.ensureAgent().then((a: WantAgent) => {
      return backgroundTaskManager.startBackgroundRunning(
        this.context, backgroundTaskManager.BackgroundMode.DATA_TRANSFER, a);
    }).then((): void => {
      hilog.info(DOMAIN, TAG, 'continuous data-transfer task started');
    }).catch((e: Error): void => {
      this.bgTaskOn = false;
      hilog.warn(DOMAIN, TAG, 'continuous task failed: %{public}s', e.message);
    });
  }

  onForeground(): void {
    // 从后台回来时补一次（长时任务空闲 10 分钟会被系统回收）
    this.startBgTask();
  }

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.startBgTask();
    Store.i.init(this.context.filesDir);
    hilog.info(DOMAIN, TAG, 'store ready, id=%{public}s pin=%{public}s',
      Store.i.id, Store.i.pin);
    LanServer.i.start().then((): void => {
      hilog.info(DOMAIN, TAG, 'server on port %{public}d ip=%{public}s',
        Store.i.port, LanServer.i.ip);
    }).catch((e: Error): void => {
      hilog.error(DOMAIN, TAG, 'server start failed: %{public}s', e.message);
    });
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'load content failed: %{public}s', JSON.stringify(err));
      }
    });
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, 'ability destroy');
  }
}
