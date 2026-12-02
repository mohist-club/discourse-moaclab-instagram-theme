import { apiInitializer } from "discourse/lib/api";
import IgDesktopToolbar from "../components/ig-desktop-toolbar";
import { desktopApp } from "../lib/ig-desktop-app";

// Client mode for the Moaclab desktop client (lib/ig-desktop-app.js): a
// body class the CSS keys off (scss/desktop-app.scss: the rail becomes the
// client's sidebar, the header gives way to the toolbar) and the toolbar
// itself, rendered outside #main-outlet-wrapper so it is never a grid item.
export default apiInitializer((api) => {
  const app = desktopApp();
  if (!app) {
    return;
  }

  // the desktop layout only: a phone-sized window keeps the mobile shell
  const sync = () => {
    const desktop = !document.documentElement.classList.contains("mobile-view");
    const body = document.body.classList;
    body.toggle("ig-desktop-app", desktop);
    body.toggle(`ig-desktop-app--${app.platform}`, desktop);
  };
  sync();
  api.onPageChange(sync);

  api.renderInOutlet("above-main-container", IgDesktopToolbar);
});
