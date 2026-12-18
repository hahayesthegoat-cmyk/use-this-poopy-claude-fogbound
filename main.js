// Fogbound desktop wrapper: opens the game in its own window.
const { app, BrowserWindow, Menu } = require('electron');
const path = require('path');

function createWindow() {
  const win = new BrowserWindow({
    width: 1600,
    height: 900,
    backgroundColor: '#07080b',
    title: 'Fogbound',
    autoHideMenuBar: true,
    webPreferences: { contextIsolation: true, nodeIntegration: false }
  });
  Menu.setApplicationMenu(null);
  // Online: load the live GitHub Pages build so the app is always up to date.
  // Offline (or if the site can't be reached): use the copy bundled inside the app.
  const LIVE = 'https://hahayesthegoat-cmyk.github.io/use-this-poopy-claude-fogbound/game/';
  const offline = () => win.loadFile(path.join(__dirname, 'game', 'index.html'));
  win.webContents.once('did-fail-load', offline);
  win.loadURL(LIVE, { extraHeaders: 'pragma: no-cache\n' }).catch(offline);
  // F11 toggles fullscreen
  win.webContents.on('before-input-event', (e, input) => {
    if (input.type === 'keyDown' && input.key === 'F11') { win.setFullScreen(!win.isFullScreen()); e.preventDefault(); }
  });
}

app.whenReady().then(createWindow);
app.on('window-all-closed', () => app.quit());
