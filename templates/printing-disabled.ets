import common from '@ohos.app.ability.common';

// Use --print at project creation to include the system print implementation.
export async function printPdf(_context: common.UIAbilityContext, _pdf: ArrayBuffer,
  _active: () => boolean): Promise<boolean> {
  return false;
}
