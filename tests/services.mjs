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
    async mkdtemp() { return '/cache/job'; },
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
