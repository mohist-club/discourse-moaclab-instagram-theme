// The Moaclab desktop client (mohist-club/mohist-club-moaclab-desktop) loads the site in
// its own window and, before any page script runs, adds
// html.moaclab-desktop and window.moaclabDesktop (window controls, native
// notifications, badge, commands from its menu and shortcuts). With
// desktop_app_mode on, the theme then draws the client's own sidebar and
// toolbar; in a browser none of this exists and nothing changes.
export function desktopApp() {
  if (!settings.desktop_app_mode) {
    return null;
  }
  const app = window.moaclabDesktop;
  return app && typeof app.command === "function" ? app : null;
}

export function isDesktopAppActive() {
  return document.body.classList.contains("ig-desktop-app");
}
