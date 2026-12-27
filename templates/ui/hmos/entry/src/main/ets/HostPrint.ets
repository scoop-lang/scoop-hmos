import common from '@ohos.app.ability.common';
import print from '@ohos.print';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';

export async function printPdf(context: common.UIAbilityContext, pdf: ArrayBuffer,
  active: () => boolean): Promise<boolean> {
  let directory = '';
  let path = '';
  const cleanup = (): void => {
    if (!directory) { return; }
    fs.unlink(path).catch(() => {}).then(() => fs.rmdir(directory)).catch(() => {});
  };
  try {
    // HarmonyOS replaces a trailing XXXXXX in the template in place.
    directory = await fs.mkdtemp(context.cacheDir + '/scoop-print-XXXXXX');
    path = directory + '/document.pdf';
    const file = await fs.open(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
    try {
      if (await fs.write(file.fd, pdf) !== pdf.byteLength) {
        throw new Error('Incomplete print data');
      }
    } finally {
      await fs.close(file);
    }
    if (!active()) { cleanup(); return false; }
    const task = await print.print([fileUri.getUriFromPath(path)], context);
    task.on('succeed', cleanup);
    task.on('fail', cleanup);
    task.on('cancel', cleanup);
    return true;
  } catch (error) {
    cleanup();
    throw error as Error;
  }
}
