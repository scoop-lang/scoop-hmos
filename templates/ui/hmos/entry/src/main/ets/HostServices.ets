import bridge from 'libscoop_bridge.so';
import common from '@ohos.app.ability.common';
import { UIContext } from '@ohos.arkui.UIContext';
import { BusinessError } from '@ohos.base';
import window from '@ohos.window';
import print from '@ohos.print';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { HostWindow } from './HostWindow';

// Request codes shared with scoop.window and the native bridge.
class Service {
  static readonly Failure: number = 0;
  static readonly Open: number = 1;
  static readonly Save: number = 2;
  static readonly Menu: number = 3;
  static readonly Print: number = 4;
  static readonly Title: number = 5;
  static readonly Exit: number = 6;
  static readonly Present: number = 7;
  static readonly Decor: number = 8;
  static readonly Maximize: number = 9;
  static readonly OpenMany: number = 10;
  static readonly Directory: number = 11;
  static readonly Cancel: number = 12;
}

// Only newlines and '%' are escaped. A literal percent sequence in a file name
// is preserved. This is separate from decoding the picker URI.
export function readField(value: string): string {
  return value.split('%0A').join('\n').split('%25').join('%');
}

function pathField(uri: string): string {
  return new fileUri.FileUri(uri).path.split('%').join('%25').split('\n').join('%0A');
}

export class HostServices {
  private context: common.UIAbilityContext;
  private host: HostWindow;
  private disposed: boolean = false;
  private active: number = 0;
  private restore?: window.WindowStatusType;
  private commands: Promise<void> = Promise.resolve();
  private menu: (id: number, value: string) => void;
  private failure: (message: string) => void;

  constructor(ui: UIContext, host: HostWindow, menu: (id: number, value: string) => void,
    failure: (message: string) => void) {
    this.context = ui.getHostContext() as common.UIAbilityContext;
    this.host = host;
    this.menu = menu;
    this.failure = failure;
  }

  dispose(): void {
    if (this.disposed) { return; }
    this.disposed = true;
    if (this.active !== 0) { bridge.reply(this.active, 0, ''); }
    this.active = 0;
  }

  finish(id: number, status: number, text: string = ''): void {
    if (this.disposed || id !== this.active || id === 0) { return; }
    this.active = 0;
    bridge.reply(id, status, text);
  }

  // Never enter a second application callback inside the original request.
  // Keep enter/leave and maximize/restore ordered even if a native promise is slow.
  handle = (kind: number, id: number, data: string | ArrayBuffer): void => {
    if (this.disposed) { return; }
    if (kind === Service.Cancel) {
      if (this.active === id) {
        this.active = 0;
        setTimeout(() => { if (!this.disposed) { this.menu(id, ''); } }, 0);
      }
      return;
    }
    if (id !== 0) { this.active = id; }
    setTimeout(() => {
      if (this.disposed) { return; }
      if (kind === Service.Failure) {
        this.failure(data as string);
      } else if (id === 0) {
        this.commands = this.commands.then(() => this.perform(kind, id, data));
      } else if (id === this.active) {
        this.perform(kind, id, data);
      }
    }, 0);
  };

  private async perform(kind: number, id: number, data: string | ArrayBuffer): Promise<void> {
    if (this.disposed) { return; }
    try {
      switch (kind) {
        case Service.Open:
        case Service.OpenMany:
        case Service.Directory:
        case Service.Save: {
          const files = await this.pick(kind, data as string);
          this.finish(id, files.length === 0 ? 0 : 1, files.map(pathField).join('\n'));
          return;
        }
        case Service.Menu:
          this.menu(id, data as string);
          return;
        case Service.Print:
          await this.printPdf(id, data as ArrayBuffer);
          this.finish(id, 1);
          return;
        case Service.Exit:
          await this.context.terminateSelf();
          return;
        default:
          if (id !== 0) { this.finish(id, -1); return; }
          await this.changeWindow(kind, data as string);
      }
    } catch (failure) {
      const code = (failure as BusinessError).code;
      if (id === 0) {
        console.warn(`ScoopScene window service ${kind} failed (${code})`);
      } else {
        this.finish(id, code > 0 && code <= 2147483647 ? -code : -1);
      }
    }
  }

  private async pick(kind: number, data: string): Promise<string[]> {
    const fields = data.split('\n');
    const suffixes = fields[0] === '' ? [] : fields[0].split(',').map((item: string) => '.' + item);
    const name = readField(fields[1]);
    const folder = readField(fields[2]);
    const dialog = new picker.DocumentViewPicker(this.context);
    if (kind === Service.Save) {
      const options = new picker.DocumentSaveOptions();
      if (folder) { options.defaultFilePathUri = fileUri.getUriFromPath(folder); }
      if (name) {
        const dot = name.lastIndexOf('.');
        const ext = dot > 0 ? name.substring(dot).toLowerCase() : '';
        const preferred = suffixes.findIndex((item: string) => item.toLowerCase() === ext);
        if (preferred > 0) { suffixes.unshift(suffixes.splice(preferred, 1)[0]); }
        options.newFileNames = [preferred < 0 ? name : name.substring(0, dot)];
      }
      if (suffixes.length > 0) { options.fileSuffixChoices = suffixes; }
      return dialog.save(options);
    }
    const options = new picker.DocumentSelectOptions();
    if (folder) { options.defaultFilePathUri = fileUri.getUriFromPath(folder); }
    if (kind !== Service.OpenMany) { options.maxSelectNumber = 1; }
    if (kind === Service.Directory) { options.selectMode = picker.DocumentSelectMode.FOLDER; }
    if (suffixes.length > 0) { options.fileSuffixFilters = [suffixes.join(',')]; }
    return dialog.select(options);
  }

  private async changeWindow(kind: number, data: string): Promise<void> {
    try {
      const main = await window.getLastWindow(this.context);
      if (this.disposed) { return; }
      if (kind === Service.Title) {
        await main.setWindowTitle(data);
      } else if (kind === Service.Decor) {
        main.setWindowDecorVisible(data !== 'extended');
        if (data === 'extended') { main.setWindowDecorHeight(48); }
      } else if (kind === Service.Maximize) {
        this.restore = undefined;
        if (data === 'maximize') {
          await main.maximize(window.MaximizePresentation.EXIT_IMMERSIVE);
        } else {
          await main.recover();
        }
      } else if (kind === Service.Present) {
        const state = main.getWindowStatus();
        if (data === 'enter') {
          if (state === window.WindowStatusType.FLOATING || state === window.WindowStatusType.MAXIMIZE) {
            await main.maximize(window.MaximizePresentation.ENTER_IMMERSIVE);
            this.restore = state;
          }
        } else if (this.restore !== undefined) {
          // The user or OS may already have changed the window while presenting.
          if (state === window.WindowStatusType.FULL_SCREEN) {
            if (this.restore === window.WindowStatusType.MAXIMIZE) {
              await main.maximize(window.MaximizePresentation.EXIT_IMMERSIVE);
            } else {
              await main.recover();
            }
          }
          this.restore = undefined;
        }
      }
      this.host.publish();
    } catch (failure) {
      console.warn(`ScoopScene window change ${kind} failed (${(failure as BusinessError).code})`);
    }
  }

  private async printPdf(id: number, pdf: ArrayBuffer): Promise<void> {
    let directory = '';
    let path = '';
    const cleanup = (): void => {
      if (!directory) { return; }
      fs.unlink(path).catch(() => {}).then(() => fs.rmdir(directory)).catch(() => {});
    };
    try {
      directory = await fs.mkdtemp(this.context.cacheDir + '/scoop-print-');
      path = directory + '/document.pdf';
      const file = await fs.open(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
      try {
        if (await fs.write(file.fd, pdf) !== pdf.byteLength) {
          throw new Error('Incomplete print data');
        }
      } finally {
        await fs.close(file);
      }
      if (this.disposed || this.active !== id) { cleanup(); return; }
      const task = await print.print([fileUri.getUriFromPath(path)], this.context);
      task.on('succeed', cleanup);
      task.on('fail', cleanup);
      task.on('cancel', cleanup);
    } catch (error) {
      cleanup();
      throw error as Error;
    }
  }
}
