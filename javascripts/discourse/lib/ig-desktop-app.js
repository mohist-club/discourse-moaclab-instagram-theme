// The Moaclab desktop client (mohist-club/mohist-club-moaclab-desktop) loads the site in
// its own window and, before any page script runs, adds
// html.moaclab-desktop and window.moaclabDesktop (window controls, native
// notifications, badge, commands from its menu and shortcuts). With
// desktop_app_mode on, the theme then draws the client's own sidebar and
// toolbar; in a browser none of this exists and nothing changes.
export function desktopApp() {
  // never inside a frame (the client's log-in dialog is one)
  if (!settings.desktop_app_mode || window.self !== window.top) {
    return null;
  }
  const app = window.moaclabDesktop;
  return app && typeof app.command === "function" ? app : null;
}

export function isDesktopAppActive() {
  return document.body.classList.contains("ig-desktop-app");
}

// The client's log-in / sign-up dialog: /login or /signup in a full-window
// frame named AUTH_FRAME over the app (api-initializers/ig-desktop-app.js).
export const AUTH_FRAME = "ig-auth-embed";

export function isAuthEmbed() {
  return window.self !== window.top && window.name === AUTH_FRAME;
}

// tell the app around the dialog (same origin only)
export function postToApp(type, data = {}) {
  try {
    window.parent.postMessage(
      { source: AUTH_FRAME, type, ...data },
      window.location.origin
    );
  } catch {
    // no parent: nothing to tell
  }
}
