import bridge from 'libscoop_bridge.so';
import { KeyCode } from '@ohos.multimodalInput.keyCode';
import { HostWindow } from '../HostWindow';
import { HostServices, readField } from '../HostServices';

// ArkUI's runtime values differ from the declaration order. HarmonyMouseInput
// uses stable action codes and zero-based button indices on every SDK.
function mouseAction(action: MouseAction): number {
  switch (action) {
    case MouseAction.Press: return 0;
    case MouseAction.Release: return 1;
    case MouseAction.Move: return 2;
    case MouseAction.ENTER_WINDOW: return 4;
    case MouseAction.LEAVE_WINDOW: return 5;
    case MouseAction.Hover: return 3;
    case MouseAction.CANCEL: return 13;
    default: return -1;
  }
}

function mouseButton(button: MouseButton): number {
  switch (button) {
    case MouseButton.Left: return 0;
    case MouseButton.Right: return 1;
    case MouseButton.Middle: return 2;
    case MouseButton.Back: return 3;
    case MouseButton.Forward: return 4;
    default: return -1;
  }
}

@Entry
@Component
struct Index {
  @StorageProp('scoopConfigurationRevision') @Watch('configurationChanged') revision: number = 0;
  @State failure: string = '';
  @State showing: boolean = false;
  @State menuX: number = 0;
  @State menuY: number = 0;
  @State items: MenuElement[] = [];
  private menuId: number = 0;
  private host?: HostWindow;
  private services?: HostServices;

  aboutToAppear(): void {
    this.host = new HostWindow(this.getUIContext());
    this.host.observe().catch(() => { console.warn('ScoopScene cannot observe host window'); });
  }

  aboutToDisappear(): void {
    this.disconnect();
    this.host?.dispose();
    this.host = undefined;
  }

  private disconnect(): void {
    this.services?.dispose();
    this.services = undefined;
    this.menuId = 0;
    this.showing = false;
    bridge.unbind();
  }

  private connect(): void {
    if (!this.host) { return; }
    this.services?.dispose();
    const services = new HostServices(this.getUIContext(), this.host,
      (id: number, data: string) => { this.showMenu(id, data); },
      (message: string) => { this.failure = message; });
    this.services = services;
    try {
      this.host.publish();
      bridge.connect(this.getUIContext(), services.handle);
      this.getUIContext().getFocusController().requestFocus('scoop-surface');
    } catch {
      this.failure = 'native host startup';
      console.error('ScoopScene native host startup failed');
    }
  }

  private showMenu(id: number, data: string): void {
    if (data === '') {
      if (this.menuId === id) { this.dismissMenu(); }
      return;
    }
    const fields = data.split('\n');
    this.menuX = Number(fields[0]);
    this.menuY = Number(fields[1]);
    this.menuId = id;
    this.items = fields.slice(2).map((item: string, index: number): MenuElement => {
      const element: MenuElement = {
        value: readField(item.substring(1)),
        enabled: item[0] === '1',
        action: () => {
          if (this.menuId !== id) { return; }
          this.menuId = 0;
          this.showing = false;
          this.services?.finish(id, 1, index.toString());
        }
      };
      return element;
    });
    this.showing = true;
  }

  private dismissMenu(): void {
    const id = this.menuId;
    this.showing = false;
    this.menuId = 0;
    if (id !== 0) { this.services?.finish(id, 0); }
  }

  configurationChanged(): void {
    this.host?.publish();
  }

  onBackPress(): boolean {
    return this.host?.back() ?? false;
  }

  private modifiers(event: BaseEvent): number {
    if (!event.getModifierKeyState) { return -1; }
    return (event.getModifierKeyState(['Ctrl']) ? 1 : 0) |
      (event.getModifierKeyState(['Shift']) ? 2 : 0) |
      (event.getModifierKeyState(['Alt']) ? 4 : 0);
  }

  private handleMouse(event: MouseEvent): void {
    if (!this.services || this.failure.length > 0) { return; }
    const action = mouseAction(event.action);
    const button = mouseButton(event.button);
    if (action < 0 || (action <= 1 && button < 0)) { return; }
    bridge.mouse(action, button, event.x, event.y, 0, 0, this.modifiers(event));
  }

  private handleAxis(event: AxisEvent): void {
    if (!this.services || this.failure.length > 0) { return; }
    const dx = event.getHorizontalAxisValue();
    const dy = event.getVerticalAxisValue();
    if (dx !== 0 || dy !== 0) {
      bridge.mouse(6, -1, event.x, event.y, -dx, -dy, this.modifiers(event));
    }
  }

  private handleKey(event: KeyEvent): void {
    if (event.keyCode === KeyCode.KEYCODE_BACK) { return; }
    const flags = (event.getModifierKeyState?.(['Ctrl']) ? 1 : 0) |
      (event.getModifierKeyState?.(['Shift']) ? 2 : 0) |
      (event.getModifierKeyState?.(['Alt']) ? 4 : 0) | (event.metaKey ? 16 : 0) |
      (event.isCapsLockOn ? 32 : 0) | (event.isNumLockOn ? 64 : 0) |
      (event.isScrollLockOn ? 128 : 0);
    bridge.key(event.keyCode, event.type === KeyType.Down, event.unicode ?? 0, flags);
    event.stopPropagation();
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      XComponent({ id: 'scoop-view', type: XComponentType.SURFACE, libraryname: 'scoop_bridge' })
        .id('scoop-surface').width('100%').height('100%')
        .focusable(true).focusOnTouch(true).defaultFocus(true)
        .onKeyPreIme((event: KeyEvent): boolean => {
          // Ordinary typing, composition and candidate selection stay with the IME.
          if (!event.getModifierKeyState?.(['Ctrl']) || event.getModifierKeyState?.(['Alt'])) {
            return false;
          }
          if ((event.keyCode >= KeyCode.KEYCODE_A && event.keyCode <= KeyCode.KEYCODE_Z) ||
              (event.keyCode >= KeyCode.KEYCODE_0 && event.keyCode <= KeyCode.KEYCODE_9)) {
            this.handleKey(event);
            return true;
          }
          return false;
        })
        .onLoad(() => { this.connect(); })
        .onAreaChange((_, area) => { this.host?.layout(area); })
        .onDestroy(() => { this.disconnect(); })
      // Place the native menu at the requested content anchor without intercepting input.
      Row().width(1).height(1).position({ x: this.menuX, y: this.menuY })
        .hitTestBehavior(HitTestMode.None)
        .bindMenu(this.showing, this.items, {
          placement: Placement.BottomLeft, onDisappear: () => { this.dismissMenu(); }
        })
      if (this.failure.length > 0) {
        Column({ space: 12 }) {
          Text('Scoop could not display this view').fontSize(20).fontColor('#252936')
          Text(this.failure).fontSize(14).fontColor('#535D70')
        }.width('100%').height('100%').justifyContent(FlexAlign.Center).backgroundColor('#F7F8FB')
      }
    }.width('100%').height('100%')
      // A native-library XComponent can bypass its ArkTS mouse handlers.
      // This parent shares its origin and size, so x and y stay local in vp.
      .onMouse((event: MouseEvent) => { this.handleMouse(event); })
      .onAxisEvent((event: AxisEvent) => { this.handleAxis(event); })
      .onKeyEvent((event: KeyEvent) => { this.handleKey(event); })
  }
}
