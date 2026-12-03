import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import DiscourseURL from "discourse/lib/url";
import { i18n } from "discourse-i18n";
import { modifier } from "ember-modifier";
import { desktopApp } from "../lib/ig-desktop-app";

// "(3) 帖子标题 - Moaclab" → "帖子标题"
function pageTitleText() {
  const site = (
    document.querySelector("meta[property='og:site_name']")?.content || ""
  ).trim();
  let title = (document.title || "").replace(/^\(\d+\)\s*/, "").trim();
  if (site && title.endsWith(` - ${site}`)) {
    title = title.slice(0, -(site.length + 3)).trim();
  }
  return title;
}

const COLLAPSED_KEY = "moaclab-desktop-sidebar-collapsed";
const COLLAPSED_CLASS = "ig-app-sidebar-collapsed";

function readCollapsed() {
  try {
    return window.localStorage.getItem(COLLAPSED_KEY) === "1";
  } catch {
    return false;
  }
}

function writeCollapsed(value) {
  try {
    window.localStorage.setItem(COLLAPSED_KEY, value ? "1" : "0");
  } catch {
    // private window or blocked storage: the choice lasts until reload
  }
}

// The desktop client's chrome (design A).
// Sidebar head (over the sidebar's top, beside the macOS traffic lights):
// show / hide the sidebar, back, forward, and a New row under them.
// Toolbar: the page title, search, reload (New post too while the sidebar
// is hidden); on Windows also the window buttons, since the client draws
// its own title bar there. The toolbar is the window's
// drag handle (data-tauri-drag-region="deep": anywhere but its controls),
// and double-clicking it maximises, as a native title bar does.
// Menu and keyboard commands from the client arrive as
// "moaclab-desktop:command" events; the ones the toolbar can do better
// than the client's fallback (search, new post, explore) are handled here.
export default class IgDesktopToolbar extends Component {
  @service router;
  @service composer;
  @service currentUser;

  @tracked query = "";
  @tracked pageTitle = "";
  @tracked collapsed = false;
  @tracked canGoBack = true;
  @tracked canGoForward = true;

  searchInput = null;
  titleObserver = null;

  constructor() {
    super(...arguments);
    this.app = desktopApp();
    if (!this.app) {
      return;
    }
    window.addEventListener("moaclab-desktop:command", this.onCommand);
    this.titleObserver = new MutationObserver(this.syncTitle);
    this.titleObserver.observe(document.head, {
      childList: true,
      characterData: true,
      subtree: true,
    });
    this.router.on("routeDidChange", this.syncHistory);
    // set, never read, while the component is being created
    this.pageTitle = pageTitleText();
    this.collapsed = readCollapsed();
    document.body.classList.toggle(COLLAPSED_CLASS, this.collapsed);
  }

  willDestroy() {
    super.willDestroy(...arguments);
    window.removeEventListener("moaclab-desktop:command", this.onCommand);
    this.titleObserver?.disconnect();
    this.router.off("routeDidChange", this.syncHistory);
    document.body.classList.remove(COLLAPSED_CLASS);
  }

  get show() {
    return !!this.app;
  }

  get isWindows() {
    return this.app?.platform === "windows";
  }

  get searchShortcut() {
    return this.app?.platform === "macos" ? "⌘K" : "Ctrl+K";
  }

  t(key) {
    return i18n(themePrefix(`ig.desktop_app.${key}`));
  }

  // the title from the observer: later than the render that read it
  @action
  syncTitle() {
    const title = pageTitleText();
    if (title !== this.pageTitle) {
      this.pageTitle = title;
    }
  }

  // the Navigation API, where the webview has it (WebView2; newer WebKit)
  @action
  syncHistory() {
    const nav = window.navigation;
    if (!nav || typeof nav.canGoBack !== "boolean") {
      return;
    }
    if (nav.canGoBack !== this.canGoBack) {
      this.canGoBack = nav.canGoBack;
    }
    if (nav.canGoForward !== this.canGoForward) {
      this.canGoForward = nav.canGoForward;
    }
  }

  get toggleLabel() {
    return this.t(this.collapsed ? "show_sidebar" : "hide_sidebar");
  }

  @action
  toggleSidebar() {
    this.collapsed = !this.collapsed;
    writeCollapsed(this.collapsed);
    document.body.classList.toggle(COLLAPSED_CLASS, this.collapsed);
  }

  registerSearchModifier = modifier((element) => {
    this.searchInput = element;
    return () => {
      if (this.searchInput === element) {
        this.searchInput = null;
      }
    };
  });

  @action
  onCommand(event) {
    const command = event.detail?.command;
    if (command === "search") {
      event.preventDefault();
      this.focusSearch();
    } else if (command === "new-topic") {
      event.preventDefault();
      this.createTopic();
    } else if (command === "toggle-sidebar") {
      event.preventDefault();
      this.toggleSidebar();
    } else if (command === "explore") {
      // the rail knows where Explore goes (instagram_explore_category)
      const href = document
        .querySelector("#ig-rail a[data-key='explore']")
        ?.getAttribute("href");
      if (href) {
        event.preventDefault();
        DiscourseURL.routeTo(href);
      }
    }
  }

  focusSearch() {
    const input =
      this.searchInput ||
      document.querySelector(".ig-app-toolbar input[type='search']");
    input?.focus();
    input?.select();
  }

  @action
  back() {
    window.history.back();
  }

  @action
  forward() {
    window.history.forward();
  }

  @action
  reload() {
    window.location.reload();
  }

  @action
  updateQuery(event) {
    this.query = event.target.value;
  }

  @action
  search(event) {
    event.preventDefault();
    const q = this.query.trim();
    DiscourseURL.routeTo(q ? `/search?q=${encodeURIComponent(q)}` : "/search");
    this.searchInput?.blur();
  }

  @action
  searchKeydown(event) {
    if (event.key === "Escape") {
      event.target.blur();
    }
  }

  @action
  createTopic() {
    if (!this.currentUser) {
      DiscourseURL.routeTo("/login");
      return;
    }
    this.composer.openNewTopic({});
  }

  @action
  minimize() {
    this.app?.minimize();
  }

  @action
  toggleMaximize() {
    this.app?.toggleMaximize();
  }

  @action
  close() {
    this.app?.close();
  }

  <template>
    {{#if this.show}}
      <div class="ig-app-sidehead">
        {{! the row beside the traffic lights is a drag handle too }}
        <div class="ig-app-sidehead__bar" data-tauri-drag-region="deep">
          <button
            type="button"
            class="ig-app-btn ig-app-btn--sidebar"
            title={{this.toggleLabel}}
            aria-label={{this.toggleLabel}}
            aria-pressed={{if this.collapsed "false" "true"}}
            {{on "click" this.toggleSidebar}}
          ></button>
          <button
            type="button"
            class="ig-app-btn ig-app-btn--back"
            title={{this.t "back"}}
            aria-label={{this.t "back"}}
            disabled={{unless this.canGoBack true}}
            {{on "click" this.back}}
          ></button>
          <button
            type="button"
            class="ig-app-btn ig-app-btn--forward"
            title={{this.t "forward"}}
            aria-label={{this.t "forward"}}
            disabled={{unless this.canGoForward true}}
            {{on "click" this.forward}}
          ></button>
        </div>
        <button
          type="button"
          class="ig-app-new"
          {{on "click" this.createTopic}}
        >
          <span class="ig-app-new__ico" aria-hidden="true"></span>
          {{this.t "new"}}
        </button>
      </div>
      <header class="ig-app-toolbar" data-tauri-drag-region="deep">
        <span class="ig-app-toolbar__title">{{this.pageTitle}}</span>
        <form class="ig-app-search" role="search" {{on "submit" this.search}}>
          <span class="ig-app-search__ico" aria-hidden="true"></span>
          <input
            type="search"
            value={{this.query}}
            placeholder={{this.t "search_placeholder"}}
            aria-label={{this.t "search"}}
            {{on "input" this.updateQuery}}
            {{on "keydown" this.searchKeydown}}
            {{this.registerSearchModifier}}
          />
          <kbd>{{this.searchShortcut}}</kbd>
        </form>
        <div class="ig-app-toolbar__actions">
          <button
            type="button"
            class="ig-app-btn ig-app-btn--reload"
            title={{this.t "reload"}}
            aria-label={{this.t "reload"}}
            {{on "click" this.reload}}
          ></button>
          <button
            type="button"
            class="ig-app-create"
            {{on "click" this.createTopic}}
          >
            <span class="ig-app-create__ico" aria-hidden="true"></span>
            {{this.t "create"}}
          </button>
          {{#if this.isWindows}}
            <div class="ig-app-wincontrols">
              <button
                type="button"
                class="ig-app-wc ig-app-wc--min"
                aria-label={{this.t "minimize"}}
                {{on "click" this.minimize}}
              ></button>
              <button
                type="button"
                class="ig-app-wc ig-app-wc--max"
                aria-label={{this.t "maximize"}}
                {{on "click" this.toggleMaximize}}
              ></button>
              <button
                type="button"
                class="ig-app-wc ig-app-wc--close"
                aria-label={{this.t "close"}}
                {{on "click" this.close}}
              ></button>
            </div>
          {{/if}}
        </div>
      </header>
    {{/if}}
  </template>
}
