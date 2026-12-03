import { apiInitializer } from "discourse/lib/api";
import IgAuthDialog from "../components/ig-auth-dialog";
import IgDesktopToolbar from "../components/ig-desktop-toolbar";
import { desktopApp, isAuthEmbed, postToApp } from "../lib/ig-desktop-app";

// Client mode for the Moaclab desktop client (lib/ig-desktop-app.js): a
// body class the CSS keys off (scss/desktop-app.scss: the rail becomes the
// client's sidebar, the header gives way to the tab bar) and the tab bar
// itself, rendered outside #main-outlet-wrapper so it is never a grid item.
//
// Log-in and sign-up open as a dialog over the app: going to /login or
// /signup opens components/ig-auth-dialog.gjs instead, a DModal like the
// search dialog with that page in a frame. The page inside
// (body.ig-auth-embed) shows only its form and reports back by
// postMessage: its height, closed, logged in, or a social log-in.
export default apiInitializer((api) => {
  if (isAuthEmbed()) {
    authEmbed(api);
    return;
  }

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

  authDialog(api);
});

const AUTH_ROUTES = { login: "/login", signup: "/signup" };

function authDialog(api) {
  const router = api.container.lookup("service:router");
  const modal = api.container.lookup("service:modal");
  router.on("routeWillChange", (transition) => {
    const path = AUTH_ROUTES[transition.to?.name];
    // a cold start on /login keeps the page
    if (!path || !transition.from || api.getCurrentUser()) {
      return;
    }
    transition.abort();
    if (!document.querySelector(".ig-auth-dialog")) {
      modal.show(IgAuthDialog, { model: { path } });
    }
  });
}

// ---- inside the dialog's frame ----
function authEmbed(api) {
  document.body.classList.add("ig-auth-embed");
  document.documentElement.classList.add("ig-auth-embed");

  // logged in (the page reloads or redirects after a successful log-in)
  if (api.getCurrentUser()) {
    postToApp("logged-in");
    return;
  }

  // the dialog sizes its card to the form
  let last = 0;
  const report = () => {
    const form = document.querySelector(".login-fullpage, .signup-fullpage");
    const height = form
      ? form.getBoundingClientRect().height
      : document.documentElement.scrollHeight;
    if (height && Math.abs(height - last) >= 1) {
      last = height;
      postToApp("size", { height });
    }
  };
  new ResizeObserver(report).observe(document.body);
  new MutationObserver(report).observe(document.body, {
    childList: true,
    subtree: true,
  });
  report();

  // a log-in that completes without a reload (e.g. a second factor step)
  api.onPageChange(() => {
    if (api.getCurrentUser()) {
      postToApp("logged-in");
    }
  });

  const providers = (api.container.lookup("service:site")?.auth_providers || [])
    .map((p) => p.name)
    .filter(Boolean);
  document.addEventListener(
    "click",
    (event) => {
      const button = event.target.closest?.(
        ".btn-social, .login-buttons button, [data-name]"
      );
      if (!button) {
        return;
      }
      const name =
        button.dataset.name ||
        [...button.classList].find((c) => providers.includes(c));
      if (name && providers.includes(name)) {
        event.preventDefault();
        event.stopImmediatePropagation();
        postToApp("external", { name });
      }
    },
    true
  );
}
