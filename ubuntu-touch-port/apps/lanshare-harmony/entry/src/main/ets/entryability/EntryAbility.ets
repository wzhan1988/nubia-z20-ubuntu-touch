import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Store } from '../common/Store';
import { LanServer } from '../common/LanServer';

const TAG: string = 'Lanshare';
const DOMAIN: number = 0x1001;

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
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
