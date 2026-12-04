import Component from "@glimmer/component";
import { cached, tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { htmlSafe } from "@ember/template";
import { modifier } from "ember-modifier";
import bodyClass from "discourse/helpers/body-class";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { NotificationLevels } from "discourse/lib/notification-levels";
import Category from "discourse/models/category";
import { i18n } from "discourse-i18n";
import { studiosParentId, takePendingStudio } from "../lib/ig-studios";
import IgStudioHeader from "./ig-studio-header";

// The studios page (instagram_studios_page), on the studio parent's
// subcategories page (/c/keyboards/13/subcategories), in two columns
// beside the site's own sidebar:
//   list (240px, scrolls on its own, sticky under the header / the
//   desktop client's tab bar): 全部 and 我的关注 (signed in) with their
//   counts, then every studio in 48px rows, the most recently updated
//   first, studios without posts last; new or unread topics give the
//   logo a story ring and a blue dot
//   content: 全部 → the parent's latest topics (studios included), tabs
//   最新 / 热门, no header; 我的关注 → the latest topics of the followed
//   categories, merged; a studio → its own page's header, the same
//   component (ig-studio-header.gjs, @embedded): logo, counts, links,
//   members, 关注 / 发帖 / share, highlights, icon tabs 帖子 / 作品 /
//   热门 / 关于
//   grid: 3 columns of 3:4 tiles, 1px gaps, the topic's image (else its
//   title); on 全部 / 我的关注 a tile carries its studio's logo
// On desktop the page itself does not scroll: the list and the content
// each scroll on their own, filling the window below the header / the
// client's tab bar (fitHeight measures where the page starts).
// Picking a row only swaps the content; the URL keeps ?studio=<slug>
// (or following) so it can be shared and survives a reload. 768–1099px:
// the list narrows to its logos; phones: the list is a row of logos.

const DAY = 24 * 60 * 60 * 1000;
const FOLLOWING = [
  NotificationLevels.WATCHING,
  NotificationLevels.WATCHING_FIRST_POST,
];
const FOLLOWING_MAX = 8; // categories fetched for 我的关注
const FOLLOWING_TOPICS = 30;

function t(key, options) {
  return i18n(themePrefix(`ig.studios.${key}`), options);
}

// the smallest generated thumbnail at least `size` wide, else the original
function imageOf(topic, size) {
  const fit = (topic.thumbnails || [])
    .filter((th) => th.url && (th.max_width || th.width || 0) >= size)
    .sort((a, b) => (a.max_width || a.width) - (b.max_width || b.width))[0];
  return fit?.url || topic.image_url || null;
}

function timeOf(topic) {
  return Date.parse(
    topic.bumped_at || topic.last_posted_at || topic.created_at
  );
}

function lastUpdate(topics) {
  const times = (topics || []).map(timeOf).filter((time) => !isNaN(time));
  return times.length ? Math.max(...times) : null;
}

function ageLabel(time) {
  if (!time) {
    return null;
  }
  const days = Math.floor((Date.now() - time) / DAY);
  if (days < 1) {
    return t("age_today");
  }
  if (days < 30) {
    return t("age_days", { count: days });
  }
  if (days < 365) {
    return t("age_months", { count: Math.floor(days / 30) });
  }
  return t("age_years", { count: Math.floor(days / 365) });
}

function logoOf(category) {
  return (
    category?.uploaded_logo?.url || category?.uploaded_logo_dark?.url || null
  );
}

function hasNews(category) {
  try {
    return (category.newTopics || 0) + (category.unreadTopics || 0) > 0;
  } catch {
    return false;
  }
}

function queryStudio() {
  return new URLSearchParams(window.location.search).get("studio") || "";
}

const Avatar = <template>
  <span class="ig-st-av {{unless @logo 'is-letter'}} {{@extra}}">
    {{#if @logo}}
      <img src={{@logo}} alt="" loading="lazy" />
    {{else}}
      {{@letter}}
    {{/if}}
  </span>
</template>;

export default class IgStudiosPage extends Component {
  @service router;
  @service currentUser;
  @service site;

  @tracked sel = queryStudio() || "all";
  @tracked tab = "latest";
  @tracked topics = [];
  @tracked loading = false;
  @tracked moreUrl = null;
  @tracked loadingMore = false;

  token = 0;

  constructor() {
    super(...arguments);
    // 我的关注 from the rail (the router drops ?studio=)
    const pending = takePendingStudio();
    if (pending) {
      this.sel = pending;
      this.writeUrl(pending);
    }
    window.addEventListener("ig:studios-pick", this.onRailPick);
    if (this.show) {
      this.load();
    }
  }

  willDestroy() {
    super.willDestroy(...arguments);
    window.removeEventListener("ig:studios-pick", this.onRailPick);
  }

  // a rail link to this page while on it (ig-navigation.js)
  onRailPick = (event) => {
    if (this.show) {
      this.pick(event.detail || "all");
    }
  };

  writeUrl(key) {
    const url = new URL(window.location.href);
    if (key === "all") {
      url.searchParams.delete("studio");
    } else {
      url.searchParams.set("studio", key);
    }
    window.history.replaceState(window.history.state, "", url.href);
    window.dispatchEvent(new CustomEvent("ig:rail-sync"));
  }

  get parentId() {
    return studiosParentId();
  }

  get parent() {
    return Category.findById(this.parentId) || null;
  }

  get categories() {
    const list = this.args.categories;
    return list ? [...list] : [];
  }

  // only on the studio parent's subcategories page; /categories (and any
  // other category's subcategories) stay Discourse's own
  get show() {
    return (
      !!this.parentId &&
      this.router.currentRouteName === "discovery.subcategories" &&
      this.categories.length > 0 &&
      this.categories.every((c) => c.parent_category_id === this.parentId)
    );
  }

  get selfPath() {
    return window.location.pathname;
  }

  get followingPath() {
    return `${window.location.pathname}?studio=following`;
  }

  get worksTag() {
    return String(settings.instagram_studio_works_tag || "").trim();
  }

  // every studio: the page's categories (with their featured topics) plus
  // any the page has not loaded yet; newest first, studios without posts
  // last
  @cached
  get studios() {
    const seen = new Set();
    const all = [];
    const add = (c, topics) => {
      if (!c || seen.has(c.id)) {
        return;
      }
      seen.add(c.id);
      const time = lastUpdate(topics);
      all.push({ category: c, time, index: all.length });
    };
    this.categories.forEach((c) => add(c, c.topics || c.featuredTopics));
    (this.site.categories || [])
      .filter((c) => c.parent_category_id === this.parentId)
      .forEach((c) => add(c, []));
    return all
      .sort(
        (a, b) =>
          (b.time || 0) - (a.time || 0) ||
          (b.category.topic_count || 0) - (a.category.topic_count || 0) ||
          a.index - b.index
      )
      .map(({ category: c, time }) => ({
        id: c.id,
        key: c.slug || String(c.id),
        category: c,
        name: c.name || "",
        letter: (c.name || "·").trim().charAt(0).toUpperCase(),
        logo: logoOf(c),
        news: hasNews(c),
        meta: c.topic_count
          ? [t("posts_short", { count: c.topic_count }), ageLabel(time)]
              .filter(Boolean)
              .join(" · ")
          : t("no_posts"),
      }));
  }

  get current() {
    if (this.sel === "all" || this.sel === "following") {
      return null;
    }
    return this.studios.find((s) => s.key === this.sel) || null;
  }

  get onAll() {
    return this.sel === "all" || (!this.onFollowing && !this.current);
  }

  get onFollowing() {
    return this.sel === "following" && !!this.currentUser;
  }

  get followedCategories() {
    return (this.site.categories || []).filter((c) =>
      FOLLOWING.includes(c.notification_level)
    );
  }

  // the right-hand counts: posts in every studio; followed categories
  get allCount() {
    return this.studios.reduce(
      (sum, s) => sum + (s.category.topic_count || 0),
      0
    );
  }

  get allLine() {
    return t("all_line", { count: this.studios.length });
  }

  get followingCount() {
    return this.followedCategories.length;
  }

  get followingLine() {
    return t("following_line", { count: this.followingCount });
  }

  // a studio: the header's icon tabs (posts = latest)
  get currentList() {
    return this.current ? [this.current.category] : [];
  }

  get headerTab() {
    return this.tab === "latest" ? "posts" : this.tab;
  }

  get tabs() {
    const list =
      this.current || this.onFollowing
        ? []
        : [
            ["latest", t("tab_latest")],
            ["top", t("tab_top")],
          ];
    return list.map(([key, label]) => ({
      key,
      label,
      active: this.tab === key,
    }));
  }

  get onAbout() {
    return !!this.current && this.tab === "about";
  }

  // ---- loading ----
  listUrl() {
    const base = this.current ? this.current.category.url : this.parent?.url;
    if (!base) {
      return null;
    }
    if (this.tab === "top") {
      return `${base}/l/top.json?period=all`;
    }
    if (this.tab === "works" && this.current) {
      return `/tags${base}/${encodeURIComponent(this.worksTag)}.json`;
    }
    return `${base}/l/latest.json`;
  }

  async load() {
    const token = ++this.token;
    this.moreUrl = null;
    if (this.onAbout) {
      this.topics = [];
      this.loading = false;
      return;
    }
    this.loading = true;
    try {
      let topics = [];
      let more = null;
      if (this.onFollowing) {
        const cats = this.followedCategories.slice(0, FOLLOWING_MAX);
        const lists = await Promise.all(
          cats.map((c) =>
            ajax(`${c.url}/l/latest.json`)
              .then((r) => r?.topic_list?.topics || [])
              .catch(() => [])
          )
        );
        const seen = new Set();
        topics = lists
          .flat()
          .filter((topic) => !seen.has(topic.id) && seen.add(topic.id))
          .sort((a, b) => timeOf(b) - timeOf(a))
          .slice(0, FOLLOWING_TOPICS);
      } else {
        const url = this.listUrl();
        if (url) {
          const result = await ajax(url);
          topics = result?.topic_list?.topics || [];
          more = result?.topic_list?.more_topics_url || null;
        }
      }
      if (token === this.token) {
        this.topics = this.withoutAbout(topics);
        this.moreUrl = more;
      }
    } catch (error) {
      if (token === this.token) {
        this.topics = [];
        popupAjaxError(error);
      }
    } finally {
      if (token === this.token) {
        this.loading = false;
      }
    }
  }

  // the "About the … category" topics stay out of the grid
  withoutAbout(topics) {
    const aboutIds = new Set(
      (this.site.categories || [])
        .map((c) => String(c.topic_url || "").match(/\/(\d+)\/?$/)?.[1])
        .filter(Boolean)
        .map(Number)
    );
    return topics.filter((topic) => !aboutIds.has(topic.id));
  }

  @action
  async loadMore() {
    if (!this.moreUrl || this.loadingMore) {
      return;
    }
    const token = this.token;
    this.loadingMore = true;
    try {
      const url = this.moreUrl.replace(
        /^(\/[^?]+?)(\.json)?(\?|$)/,
        "$1.json$3"
      );
      const result = await ajax(url);
      if (token === this.token) {
        this.topics = [
          ...this.topics,
          ...this.withoutAbout(result?.topic_list?.topics || []),
        ];
        this.moreUrl = result?.topic_list?.more_topics_url || null;
      }
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.loadingMore = false;
    }
  }

  // ---- grid ----
  get tiles() {
    const byId = new Map(this.studios.map((s) => [s.id, s]));
    const badges = !this.current;
    return this.topics.map((topic, index) => {
      const studio = badges ? byId.get(topic.category_id) : null;
      return {
        id: topic.id,
        title: topic.fancy_title
          ? htmlSafe(topic.fancy_title)
          : topic.title || "",
        url: `/t/${topic.slug || "topic"}/${topic.id}`,
        image: imageOf(topic, 400),
        eager: index < 6,
        badge: studio?.logo || null,
        badgeLetter: studio && !studio.logo ? studio.letter : null,
      };
    });
  }

  get empty() {
    return !this.loading && !this.onAbout && this.topics.length === 0;
  }

  get emptyText() {
    if (this.onFollowing) {
      return this.followedCategories.length ? t("empty") : t("following_none");
    }
    return t("empty");
  }

  // ---- actions ----
  @action
  pick(key, event) {
    event?.preventDefault();
    if (key === this.sel) {
      return;
    }
    this.sel = key;
    this.tab = "latest";
    this.writeUrl(key);
    this.pane?.scrollTo({ top: 0 });
    window.scrollTo({ top: 0 });
    this.load();
  }

  @action
  setTab(key) {
    if (key !== this.tab) {
      this.tab = key;
      this.load();
    }
  }

  @action
  setHeaderTab(key) {
    this.setTab(key === "posts" ? "latest" : key);
  }

  <template>
    {{#if this.show}}
      {{bodyClass "ig-studios-page"}}
      <section class="ig-st" {{this.fitHeight}}>
        <nav class="ig-st__list" aria-label={{t "list_title"}}>
          <h2 class="ig-st__list-title">
            {{t "list_title"}}
            <span class="ig-st__list-count">{{this.studios.length}}</span>
          </h2>
          <a
            href={{this.selfPath}}
            class="ig-st-row ig-st-row--all {{if this.onAll 'is-active'}}"
            aria-current={{if this.onAll "page"}}
            {{on "click" (fn this.pick "all")}}
          >
            <span class="ig-st-av ig-st-av--all" aria-hidden="true"></span>
            <span class="ig-st-row__text">
              <span class="ig-st-row__name">{{t "all"}}</span>
            </span>
            <span
              class="ig-st-row__count"
              title={{this.allLine}}
            >{{this.allCount}}</span>
          </a>
          {{#if this.currentUser}}
            <a
              href={{this.followingPath}}
              class="ig-st-row ig-st-row--following
                {{if this.onFollowing 'is-active'}}"
              aria-current={{if this.onFollowing "page"}}
              {{on "click" (fn this.pick "following")}}
            >
              <span
                class="ig-st-av ig-st-av--following"
                aria-hidden="true"
              ></span>
              <span class="ig-st-row__text">
                <span class="ig-st-row__name">{{t "following_title"}}</span>
              </span>
              <span
                class="ig-st-row__count"
                title={{this.followingLine}}
              >{{this.followingCount}}</span>
            </a>
          {{/if}}
          <div class="ig-st__sep" role="separator"></div>
          {{#each this.studios as |studio|}}
            <a
              href={{studio.category.url}}
              class="ig-st-row
                {{if studio.news 'has-news'}}
                {{if (this.isSel studio.key) 'is-active'}}"
              data-studio={{studio.key}}
              title={{studio.name}}
              {{on "click" (fn this.pick studio.key)}}
            >
              <span class="ig-st-ring">
                <Avatar @logo={{studio.logo}} @letter={{studio.letter}} />
              </span>
              <span class="ig-st-row__text">
                <span class="ig-st-row__name">{{studio.name}}</span>
                <span class="ig-st-row__meta">{{studio.meta}}</span>
              </span>
              {{#if studio.news}}
                <span class="ig-st-row__dot" aria-label={{t "news"}}></span>
              {{/if}}
            </a>
          {{/each}}
        </nav>

        <div class="ig-st__pane" {{this.setPane}}>
          <div class="ig-st__main">
            {{#each this.currentList key="id" as |category|}}
              <IgStudioHeader
                @category={{category}}
                @embedded={{true}}
                @tab={{this.headerTab}}
                @onTab={{this.setHeaderTab}}
              />
            {{/each}}

            {{#if this.tabs.length}}
              <div class="ig-st-tabs" role="tablist">
                {{#each this.tabs as |tab|}}
                  <button
                    type="button"
                    role="tab"
                    class="ig-st-tab {{if tab.active 'is-active'}}"
                    data-tab={{tab.key}}
                    aria-selected={{if tab.active "true" "false"}}
                    {{on "click" (fn this.setTab tab.key)}}
                  >{{tab.label}}</button>
                {{/each}}
              </div>
            {{else if this.onFollowing}}
              <h1 class="ig-st__heading">{{t "following_title"}}</h1>
            {{/if}}

            {{#if this.onAbout}}
              {{! the header shows the about topic }}
            {{else if this.loading}}
              <div class="ig-st-grid is-loading" aria-busy="true">
                <span class="ig-st-tile ig-st-tile--ghost"></span>
                <span class="ig-st-tile ig-st-tile--ghost"></span>
                <span class="ig-st-tile ig-st-tile--ghost"></span>
              </div>
            {{else if this.empty}}
              <p class="ig-st__empty">{{this.emptyText}}</p>
            {{else}}
              <div class="ig-st-grid">
                {{#each this.tiles as |tile|}}
                  <a
                    class="ig-st-tile {{unless tile.image 'is-text'}}"
                    href={{tile.url}}
                    data-topic-id={{tile.id}}
                  >
                    {{#if tile.image}}
                      <img
                        src={{tile.image}}
                        alt=""
                        loading={{if tile.eager "eager" "lazy"}}
                      />
                    {{/if}}
                    <span class="ig-st-tile__title">{{tile.title}}</span>
                    {{#if tile.badge}}
                      <img
                        class="ig-st-tile__badge"
                        src={{tile.badge}}
                        alt=""
                        loading="lazy"
                      />
                    {{else if tile.badgeLetter}}
                      <span
                        class="ig-st-tile__badge is-letter"
                      >{{tile.badgeLetter}}</span>
                    {{/if}}
                  </a>
                {{/each}}
              </div>
              {{#if this.moreUrl}}
                <button
                  type="button"
                  class="ig-st-more"
                  disabled={{this.loadingMore}}
                  {{on "click" this.loadMore}}
                >{{t "load_more"}}</button>
              {{/if}}
            {{/if}}
          </div>
        </div>
      </section>
    {{/if}}
  </template>

  isSel = (key) => this.sel === key;

  pane = null;

  // the two columns fill the window from where the page starts down
  fitHeight = modifier((element) => {
    const fit = () => {
      if (window.innerWidth < 768) {
        element.style.removeProperty("--ig-st-height");
        return;
      }
      const top = element.getBoundingClientRect().top + window.scrollY;
      element.style.setProperty(
        "--ig-st-height",
        `${Math.max(320, Math.round(window.innerHeight - top))}px`
      );
    };
    const frame = requestAnimationFrame(fit);
    fit();
    window.addEventListener("resize", fit);
    return () => {
      cancelAnimationFrame(frame);
      window.removeEventListener("resize", fit);
    };
  });

  setPane = modifier((element) => {
    this.pane = element;
    return () => {
      if (this.pane === element) {
        this.pane = null;
      }
    };
  });
}
