import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { htmlSafe } from "@ember/template";
import { modifier } from "ember-modifier";
import DModal from "discourse/components/d-modal";
import getURL from "discourse/lib/get-url";
import { i18n } from "discourse-i18n";
import { AUTH_FRAME } from "../lib/ig-desktop-app";

const MIN_HEIGHT = 320;

// The desktop client's log-in / sign-up dialog: a DModal like the search
// dialog (same backdrop, centred card; Esc or a click outside closes it)
// holding /login or /signup in a frame. The page inside
// (api-initializers/ig-desktop-app.js, body.ig-auth-embed) shows only its
// form on the card's colour and reports by postMessage: its height (the
// card grows to fit; the frame stays hidden until the first one), closed,
// logged in (the app reloads), or a social log-in, which the app starts
// itself because the providers' pages refuse to load in a frame.
export default class IgAuthDialog extends Component {
  @tracked height = 0;

  get src() {
    return getURL(this.args.model?.path || "/login");
  }

  get frameTitle() {
    return i18n(
      themePrefix(
        this.args.model?.path === "/signup"
          ? "ig.auth.signup_title"
          : "ig.auth.login_title"
      )
    );
  }

  get ready() {
    return this.height > 0;
  }

  get frameStyle() {
    return htmlSafe(`height: ${Math.max(this.height, MIN_HEIGHT)}px`);
  }

  get closeLabel() {
    return i18n(themePrefix("ig.auth.close"));
  }

  listen = modifier((frame) => {
    const onMessage = (event) => {
      const data = event.data;
      if (
        event.origin !== window.location.origin ||
        event.source !== frame.contentWindow ||
        data?.source !== AUTH_FRAME
      ) {
        return;
      }
      if (data.type === "size") {
        const height = Math.ceil(Number(data.height) || 0);
        if (height > 0 && height !== this.height) {
          this.height = height;
        }
      } else if (data.type === "close") {
        this.args.closeModal();
      } else if (data.type === "logged-in") {
        this.args.closeModal();
        window.location.reload();
      } else if (data.type === "external" && /^[\w-]+$/.test(data.name || "")) {
        this.args.closeModal();
        startExternalLogin(data.name);
      }
    };
    window.addEventListener("message", onMessage);
    // a page that never reports (an error page): show it anyway
    const fallback = setTimeout(() => {
      if (!this.height) {
        this.height = 480;
      }
    }, 8000);
    const focus = () => frame.contentWindow?.focus();
    frame.addEventListener("load", focus);
    return () => {
      window.removeEventListener("message", onMessage);
      frame.removeEventListener("load", focus);
      clearTimeout(fallback);
    };
  });

  @action
  close() {
    this.args.closeModal();
  }

  <template>
    <DModal
      @closeModal={{@closeModal}}
      @hideHeader={{true}}
      class="ig-auth-dialog {{if this.ready 'is-ready'}}"
    >
      <:body>
        <button
          type="button"
          class="ig-auth-dialog__close"
          aria-label={{this.closeLabel}}
          title={{this.closeLabel}}
          {{on "click" this.close}}
        ></button>
        {{#unless this.ready}}
          <div class="ig-auth-dialog__loading">
            <div class="spinner"></div>
          </div>
        {{/unless}}
        <iframe
          class="ig-auth-dialog__frame"
          name={{AUTH_FRAME}}
          title={{this.frameTitle}}
          src={{this.src}}
          style={{this.frameStyle}}
          {{this.listen}}
        ></iframe>
      </:body>
    </DModal>
  </template>
}

// what Discourse's own social log-in buttons do: POST to /auth/<provider>
// with a fresh CSRF token (the page has no csrf-token meta tag any more;
// without a valid token Discourse answers "authorization timed out, or you
// have switched browsers")
export async function startExternalLogin(name) {
  let token = "";
  try {
    const response = await fetch(getURL("/session/csrf"), {
      headers: {
        "X-Requested-With": "XMLHttpRequest",
        Accept: "application/json",
      },
      credentials: "same-origin",
    });
    token = (await response.json())?.csrf || "";
  } catch {
    token = document.querySelector("meta[name='csrf-token']")?.content || "";
  }
  const form = document.createElement("form");
  form.method = "post";
  form.action = getURL(`/auth/${name}`);
  const input = document.createElement("input");
  input.type = "hidden";
  input.name = "authenticity_token";
  input.value = token;
  form.append(input);
  document.body.append(form);
  form.submit();
}
