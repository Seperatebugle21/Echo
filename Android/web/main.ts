import { installBridge } from './bridge';
import { installBackButton, installInsets, installMediaSession } from './system';
import { applyAndroidTexts } from './texts';
import './android.css';

// Echo for Android: the Windows interface (the same design as iOS) on top of an Android backend.

document.documentElement.classList.add('android');
installInsets();
installMediaSession();
applyAndroidTexts();

installBridge().then(async () => {
  await import('../../Windows/src/main');
  const { useUI } = await import('../../Windows/src/store/ui');
  const { useMenu } = await import('../../Windows/src/components/controls');
  // echo://link?… from the QR code of Echo for Windows: pair and show Settings → Connect to PC.
  const { Native } = await import('./native');
  const linkClient = await import('../../Windows/src/lib/linkClient');
  void Native.addListener('openLink', async ({ url }) => {
    await linkClient.wireLinkClient();
    useUI.getState().push({ name: 'settings', page: 'link' });
    await linkClient.openLink(url);
  });
  installBackButton(() => {
    const ui = useUI.getState();
    if (useMenu.getState().items) { useMenu.getState().close(); return true; }
    if (ui.confirm) { ui.confirm.resolve(false); useUI.setState({ confirm: null }); return true; }
    if (ui.sheets.length) { if (ui.sheetStack.length) ui.sheetPop(); else ui.closeSheet(); return true; }
    if (ui.nowPlaying) { if (ui.panel) ui.setPanel(null); else ui.closeNowPlaying(); return true; }
    if ((ui.stacks[ui.tab] ?? []).length) { ui.pop(); return true; }
    return false;
  });
});
