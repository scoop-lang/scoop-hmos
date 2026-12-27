import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { Configuration } from '@ohos.app.ability.Configuration';
import bridge from 'libscoop_bridge.so';

export default class EntryAbility extends UIAbility {
  onWindowStageCreate(stage: window.WindowStage): void {
    stage.loadContent('pages/Index', (error) => {
      if (error.code) {
        console.error(`ScoopScene page load failed (${error.code})`);
        return;
      }
      if (__EXTENDED_TITLE__) {
        try {
          // Keep the system title buttons, drag gestures and resize borders.
          const main = stage.getMainWindowSync();
          main.setWindowDecorVisible(false);
          main.setWindowDecorHeight(48);
        } catch {
          console.warn('ScoopScene extended title unavailable');
        }
      }
      AppStorage.setOrCreate('scoopConfigurationRevision',
        (AppStorage.get<number>('scoopConfigurationRevision') ?? 0) + 1);
    });
  }

  onForeground(): void {
    bridge.activity(true);
  }

  onBackground(): void {
    bridge.activity(false);
  }

  onConfigurationUpdate(configuration: Configuration): void {
    AppStorage.setOrCreate<Configuration>('scoopConfiguration', configuration);
    AppStorage.setOrCreate('scoopConfigurationRevision',
      (AppStorage.get<number>('scoopConfigurationRevision') ?? 0) + 1);
  }

  onWindowStageDestroy(): void {
    bridge.close();
  }

  onDestroy(): void {
    bridge.close();
  }
}
