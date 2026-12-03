import { apiInitializer } from "discourse/lib/api";
import getURL from "discourse/lib/get-url";
import IgDesktopToolbar from "../components/ig-desktop-toolbar";
import {
  AUTH_FRAME,
  desktopApp,
  isAuthEmbed,
  postToApp,
} from "../lib/ig-desktop-app";

// Client mode for the Moaclab desktop client (lib/ig-desktop-app.js): a
// body class the CSS keys off (scss/desktop-app.scss: the rail becomes the
// client's sidebar, the header gives way to the tab bar) and the tab bar
// itself, rendered outside #main-outlet-wrapper so it is never a grid item.
//
// Log-in and sign-up open as a dialog over the app: going to /login or
// /signup opens that page in a transparent full-window frame instead; the
// page inside (body.ig-auth-embed) shows only its card on a dimmed
// backdrop. It reports back by postMessage: closed, logged in (the app
// reloads), or a social log-in, which the app starts itself because the
// provider's pages refuse to load in a frame.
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
  router.on("routeWillChange", (transition) => {
    const path = AUTH_ROUTES[transition.to?.name];
    // a cold start on /login keeps the page
    if (!path || !transition.from || api.getCurrentUser()) {
      return;
    }
    transition.abort();
    openAuthFrame(path);
  });

  window.addEventListener("message", (event) => {
    const data = event.data;
    if (
      event.origin !== window.location.origin ||
      data?.source !== AUTH_FRAME
    ) {
      return;
    }
    if (data.type === "close") {
      closeAuthFrame();
    } else if (data.type === "logged-in") {
      closeAuthFrame();
      window.location.reload();
    } else if (data.type === "external" && /^[\w-]+$/.test(data.name || "")) {
      closeAuthFrame();
      startExternalLogin(data.name);
    }
  });
}

function openAuthFrame(path) {
  if (document.querySelector(".ig-auth-frame")) {
    return;
  }
  const frame = document.createElement("iframe");
  frame.className = "ig-auth-frame";
  frame.name = AUTH_FRAME;
  frame.title = path === "/signup" ? "Sign up" : "Log in";
  frame.src = getURL(path);
  document.body.append(frame);
  document.body.classList.add("ig-auth-frame-open");
  frame.addEventListener("load", () => frame.contentWindow?.focus());
}

function closeAuthFrame() {
  document.querySelector(".ig-auth-frame")?.remove();
  document.body.classList.remove("ig-auth-frame-open");
}

// what Discourse's own social log-in buttons do: POST to /auth/<provider>
function startExternalLogin(name) {
  const form = document.createElement("form");
  form.method = "post";
  form.action = getURL(`/auth/${name}`);
  const token = document.createElement("input");
  token.type = "hidden";
  token.name = "authenticity_token";
  token.value =
    document.querySelector("meta[name='csrf-token']")?.content || "";
  form.append(token);
  document.body.append(form);
  form.submit();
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
