// Exercise the actual template's async host logic without a device. The view
// DSL and native bridge are checked separately by an SDK HAP build.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import test from 'node:test';
import { setImmediate } from 'node:timers/promises';
import { runInNewContext } from 'node:vm';

const directory = new URL('../templates/ui/hmos/entry/src/main/ets/', import.meta.url);
const source = ['HostPrint.ets', 'HostServices.ets']
  .map(name => readFileSync(new URL(name, directory), 'utf8'))
  .join('\n').replace(/^import .+;$/gm, '').replace(/^export /gm, '');
const script = stripTypeScriptTypes(source) + '\nHostServices';

test('the parent sends local pointer events with stable action and button codes', () => {
  const page = readFileSync(new URL('pages/Index.ets', directory), 'utf8');
  // Native-library XComponents can consume events without invoking their ArkTS
  // handlers. Only the enclosing Stack receives them on the desktop emulator.
  const parent = page.slice(page.lastIndexOf("}.width('100%').height('100%')"));
  assert.match(parent, /\.onMouse\(/);
  assert.match(parent, /\.onAxisEvent\(/);
  const mapping = page.slice(page.indexOf('function mouseAction'), page.indexOf('@Entry'));
  const handlers = page.slice(page.indexOf('private modifiers('), page.indexOf('private handleKey('));
  const sent = [];
  // Runtime numbers observed on 2in1 differ from declaration order. Hover is
  // reserved and currently shares its code with ENTER_WINDOW.
  const MouseAction = { Press: 1, Release: 2, Move: 3, Hover: 4, ENTER_WINDOW: 4, LEAVE_WINDOW: 5, CANCEL: 13 };
  const MouseButton = { None: 0, Left: 1, Right: 2, Middle: 4, Back: 8, Forward: 16 };
  const host = runInNewContext(stripTypeScriptTypes(mapping +
    'class Host { services = true; failure = ""; ' + handlers + '} new Host()'), {
    MouseAction, MouseButton, bridge: { mouse: (...args) => sent.push(args) },
  });
  for (const [button, index] of [[1, 0], [2, 1], [4, 2], [8, 3], [16, 4]]) {
    for (const action of [1, 2]) {
      host.handleMouse({ action, button, x: 20.5, y: 30,
        getModifierKeyState: ([key]) => key === 'Ctrl' || key === 'Shift' });
      assert.deepEqual(sent.shift(), [action - 1, index, 20.5, 30, 0, 0, 3]);
    }
  }
  for (const [action, expected] of [[3, 2], [4, 4], [5, 5], [13, 13]]) {
    host.handleMouse({ action, button: 0, x: 21, y: 31 });
    assert.deepEqual(sent.shift(), [expected, -1, 21, 31, 0, 0, -1]);
  }
  host.handleMouse({ action: 1, button: 0 });
  host.handleMouse({ action: 99, button: 1 });
  host.handleAxis({ x: 10, y: 11, getHorizontalAxisValue: () => 2, getVerticalAxisValue: () => -4 });
  assert.deepEqual(sent, [[6, -1, 10, 11, -2, 4, -1]]);
});

function fixture(overrides) {
  const replies = [], menus = [], pending = [], failures = [];
  const Services = runInNewContext(script, {
    bridge: { reply: (...args) => replies.push(args) },
    setTimeout: job => pending.push(job),
    fileUri: {
      FileUri: class { constructor(path) { this.path = path; } },
      getUriFromPath: path => 'file://' + path,
    },
    ...overrides,
  });
  const ui = { getHostContext: () => ({ cacheDir: '/cache' }) };
  const host = new Services(ui, { publish() {} },
    (...args) => menus.push(args), message => failures.push(message));
  const flush = async () => {
    for (const job of pending.splice(0)) job();
    await setImmediate();
  };
  return { host, replies, menus, failures, flush };
}

test('picker suffix ordering, literal escapes and cancellation', async () => {
  const options = [];
  const picker = {
    DocumentSaveOptions: class {},
    DocumentSelectOptions: class {},
    DocumentViewPicker: class {
      async save(value) { options.push(value); return ['/文档/文件%0A.pdf']; }
      async select(value) { options.push(value); return []; }
    },
  };
  const { host, replies, flush } = fixture({ picker });
  host.handle(2, 1, 'txt,pdf\n文件%250A.PDF\n/文档');
  assert.equal(options.length, 0);
  await flush();
  assert.deepEqual([...options[0].fileSuffixChoices], ['.pdf', '.txt']);
  assert.deepEqual([...options[0].newFileNames], ['文件%0A']);
  assert.equal(options[0].defaultFilePathUri, 'file:///文档');
  host.handle(1, 2, '\n\n');
  await flush();
  assert.equal(options[1].maxSelectNumber, 1);
  assert.equal(options[1].fileSuffixFilters, undefined);
  assert.deepEqual(replies, [[1, 1, '/文档/文件%250A.pdf'], [2, 0, '']]);
});

test('a stale picker, an explicit menu dismissal and teardown cannot deliver twice', async () => {
  const late = Promise.withResolvers();
  const picker = {
    DocumentSelectOptions: class {},
    DocumentViewPicker: class { select() { return late.promise; } },
  };
  const { host, replies, menus, flush } = fixture({ picker });
  host.handle(1, 4, '\n\n');
  await flush();
  host.handle(12, 4, '');
  host.handle(3, 5, '1\n2\n1Print');
  late.resolve(['/stale']);
  await flush();
  assert.deepEqual(menus.at(-1), [5, '1\n2\n1Print']);
  host.finish(5, 0);
  host.finish(5, 1, '0');
  host.handle(1, 6, '\n\n');
  host.dispose();
  host.dispose();
  await flush();
  assert.deepEqual(replies, [[5, 0, ''], [6, 0, '']]);
});

test('presentation restores only a state changed by this host', async () => {
  const actions = [];
  let state = 2;
  const main = {
    getWindowStatus: () => state,
    async maximize(mode) { actions.push(mode); state = mode === 'enter' ? 1 : 2; },
    async recover() { actions.push('recover'); state = 4; },
  };
  const window = {
    WindowStatusType: { FULL_SCREEN: 1, MAXIMIZE: 2, FLOATING: 4 },
    MaximizePresentation: { ENTER_IMMERSIVE: 'enter', EXIT_IMMERSIVE: 'maximize' },
    async getLastWindow() { return main; },
  };
  const { host, flush } = fixture({ window });
  for (state of [2, 4, 1]) {
    host.handle(7, 0, 'enter');
    host.handle(7, 0, 'leave');
    await flush();
  }
  assert.deepEqual(actions, ['enter', 'maximize', 'enter', 'recover']);
});

test('system preview owns its file until completion and error details stay private', async () => {
  const events = {}, deleted = [];
  const fs = {
    OpenMode: { CREATE: 1, WRITE_ONLY: 2 },
    async mkdtemp(template) {
      assert.equal(template, '/cache/scoop-print-XXXXXX');
      return '/cache/job';
    },
    async open() { return { fd: 8 }; },
    async write(fd, data) { return data.byteLength; },
    async close() {},
    async unlink(path) { deleted.push(path); },
    async rmdir(path) { deleted.push(path); },
  };
  const print = { async print() { return { on(name, fn) { events[name] = fn; } }; } };
  const { host, flush, replies } = fixture({ fs, print });
  host.handle(4, 1, new ArrayBuffer(12));
  await flush();
  assert.deepEqual(replies, [[1, 1, '']]);
  assert.deepEqual(deleted, []);
  events.cancel();
  await flush();
  assert.deepEqual(deleted, ['/cache/job/document.pdf', '/cache/job']);
  print.print = async () => { throw { code: 201, message: 'private document path' }; };
  host.handle(4, 2, new ArrayBuffer(12));
  await flush();
  assert.deepEqual(replies.at(-1), [2, -201, '']);
  assert.equal(deleted.length, 4);
});
