#!/usr/bin/env electron

import { app, BrowserWindow } from 'electron';

const ARG_OFFSET = 2;
const DEFAULT_CALLBACK_URL = 'http://localhost:8080';
const CLOSE_DELAY_MS = 1000;
const WINDOW_WIDTH = 900;
const WINDOW_HEIGHT = 720;
const NOT_FOUND = -1;
const PREFIX_LENGTH = 2;

const args = process.argv.slice(ARG_OFFSET);

// Parse named arguments (--key=value) and positional arguments
/** @type {Record<string, string | boolean>} */
const argv = {};
for (const [index, arg] of args.entries()) {
  const i = arg.indexOf('=');
  if (arg.startsWith('--')) {
    const key = i === NOT_FOUND ? arg : arg.slice(0, i);
    const value = i === NOT_FOUND ? true : arg.slice(i + 1);
    argv[key.slice(PREFIX_LENGTH)] = value;
  } else if (index === 0 && !argv.authorizeUrl) {
    argv.authorizeUrl = arg;
  } else if (index === 1 && !argv.callbackUrl) {
    argv.callbackUrl = arg;
  }
}

/**
 * Reports a failed step that runs in the background. A navigation can be superseded by another, so the session goes on.
 * @param {unknown} error - the reason the step failed
 */
const reportFailure = (error) => {
  process.stderr.write(`${String(error)}\n`);
};

/**
 * Reports a failed page load. A load that a newer load supersedes is aborted, and an abort is not a failure.
 * @param {unknown} error - the reason the load failed
 */
const reportLoadFailure = (error) => {
  if (!String(error).includes('ERR_ABORTED')) {
    reportFailure(error);
  }
};

/**
 * Starts a step without waiting for it. A failure goes to onFailure, so no rejection is left unhandled.
 * @param {() => Promise<void>} step - the work to start
 * @param {(error: unknown) => void} onFailure - receives the reason the step failed
 */
const startInBackground = (step, onFailure) => {
  // The explicit void marks this fire-and-forget start, which no-floating-promises requires to be explicit.
  void (async () => {
    try {
      await step();
    } catch (error) {
      onFailure(error);
    }
  })();
};

/**
 * @returns {Promise<void>} resolves when the window has been created and the authorize page has started loading
 */
async function createWindow() {
  const { authorizeUrl } = argv;
  const givenCallback = argv.callbackUrl;
  const callbackUrl = givenCallback === undefined || givenCallback === '' ? DEFAULT_CALLBACK_URL : givenCallback;
  const { resetCookies } = argv;
  const url = new URL(String(authorizeUrl));
  const redirectUrl = url.searchParams.get('redirect_uri');

  const mainWindow = new BrowserWindow({
    height: WINDOW_HEIGHT,
    width: WINDOW_WIDTH,
  });

  if (resetCookies) {
    await mainWindow.webContents.session.clearStorageData({
      storages: ['cookies'],
    });
  }

  mainWindow.webContents.on('will-redirect', (event, redirected) => {
    if (redirected.startsWith(String(redirectUrl))) {
      event.preventDefault();
      const interceptedUrl = new URL(redirected);
      const newCallbackUrl = new URL(String(callbackUrl));
      for (const [key, value] of interceptedUrl.searchParams) {
        newCallbackUrl.searchParams.append(key, value);
      }
      startInBackground(() => mainWindow.loadURL(newCallbackUrl.toString()), reportLoadFailure);
    }
  });

  /**
   * Closes the window once the page shows that the code or token was received.
   * @returns {Promise<void>} resolves when the page has been read
   */
  const closeWhenReceived = async () => {
    try {
      /** @type {unknown} */
      const content = await mainWindow.webContents.executeJavaScript('document.body.innerText');
      if (typeof content === 'string' && content.includes('Code/Token received')) {
        setTimeout(() => {
          mainWindow.close();
        }, CLOSE_DELAY_MS);
      }
    } catch {
      // Ignore errors from reading page content
    }
  };
  // The load event has no way to await the page check, so the check runs on its own and reports any failure.
  mainWindow.webContents.on('did-finish-load', () => {
    startInBackground(closeWhenReceived, reportFailure);
  });

  // A redirect that arrives at once supersedes this load, so it runs in the background and only a real failure is reported.
  startInBackground(() => mainWindow.loadURL(String(authorizeUrl)), reportLoadFailure);
}

// The listeners are registered before the first window starts, so no event can be missed while it loads.
app.on('window-all-closed', () => {
  app.quit();
});

app.on('activate', () => {
  if (BrowserWindow.getAllWindows().length === 0) {
    startInBackground(createWindow, reportFailure);
  }
});

/**
 * A failure to set up the first window ends the process with status 1: no window is open, so nothing else would end it.
 * @param {unknown} error - the reason the start failed
 */
const startFailed = (error) => {
  reportFailure(error);
  app.exit(1);
};

const start = async () => {
  await app.whenReady();
  await createWindow();
};

startInBackground(start, startFailed);
