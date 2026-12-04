import Component from "@glimmer/component";
import { cached, tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { htmlSafe } from "@ember/template";
import bodyClass from "discourse/helpers/body-class";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { NotificationLevels } from "discourse/lib/notification-levels";
import DiscourseURL from "discourse/lib/url";
import Category from "discourse/models/category";
import { i18n } from "discourse-i18n";
import { studiosParentId, takePendingStudio } from "../lib/ig-studios";
import { studioLinks, webUrl, worksTagExists } from "./ig-studio-header";

// The studios page (instagram_studios_page), on the studio parent's
// subcategories page (/c/keyboards/13/subcategories), in two columns
// beside the site's own sidebar:
//   list (352px, scrolls on its own, sticky under the header / the
//   desktop client's tab bar): 全部, 我的关注 (signed in), then every
//   studio, the most recently updated first, studios without posts last;
//   a blue dot marks new or unread topics
//   content: 全部 → the parent's latest topics (studios included), tabs
//   最新 / 热门, no header; 我的关注 → the latest topics of the followed
//   categories, merged; a studio → a compact header (logo in a story
//   ring, name, 进入主页 to its own page, counts, description, 关注 /
//   发帖, Discord / website) and tabs 帖子 / 作品 / 热门 / 关于
//   grid: 3 columns of 3:4 tiles, 1px gaps, the topic's image (else its
//   title); on 全部 / 我的关注 a tile carries its studio's logo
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

function updatedLabel(time) {
  if (!time) {
    return t("no_posts");
  }
  const days = Math.floor((Date.now() - time) / DAY);
  if (days < 1) {
    return t("updated_today");
  }
  if (days < 30) {
    return t("updated_days", { count: days });
  }
  if (days < 365) {
    return t("updated_months", { count: Math.floor(days / 30) });
  }
  return t("updated_years", { count: Math.floor(days / 365) });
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
  @service composer;
  @service site;

  @tracked sel = queryStudio() || "all";
  @tracked tab = "latest";
  @tracked topics = [];
  @tracked loading = false;
  @tracked moreUrl = null;
  @tracked loadingMore = false;
  @tracked worksAvailable = false;
  @tracked levels = {};
  @tracked busy = false;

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
    const tag = this.worksTag;
    if (tag) {
      worksTagExists(tag).then((exists) => {
        if (!this.isDestroying && !this.isDestroyed) {
          this.worksAvailable = exists;
        }
      });
    }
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
          ? `${t("posts_line", { count: c.topic_count })} · ${updatedLabel(time)}`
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

  get allLine() {
    return t("all_line", { count: this.studios.length });
  }

  get followingLine() {
    return t("following_line", { count: this.followedCategories.length });
  }

  get tabs() {
    const list = this.current
      ? [
          ["latest", t("tab_posts")],
          ...(this.worksTag && this.worksAvailable
            ? [["works", t("tab_works")]]
            : []),
          ["top", t("tab_top")],
          ["about", t("tab_about")],
        ]
      : this.onFollowing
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

  // ---- studio header ----
  get studioStats() {
    const c = this.current?.category;
    if (!c) {
      return "";
    }
    return t("stats", {
      posts: c.topic_count || 0,
      replies: Math.max((c.post_count || 0) - (c.topic_count || 0), 0),
    });
  }

  get studioBio() {
    return this.current?.category?.description_text || "";
  }

  get following() {
    const c = this.current?.category;
    if (!c) {
      return false;
    }
    const level = this.levels[c.id] ?? c.notification_level;
    return FOLLOWING.includes(level);
  }

  get links() {
    const entry = this.current ? studioLinks(this.current.id) : null;
    return {
      discord: webUrl(entry?.discord),
      website: webUrl(entry?.website),
    };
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
  async toggleFollow() {
    const c = this.current?.category;
    if (!c) {
      return;
    }
    if (!this.currentUser) {
      DiscourseURL.routeTo("/login");
      return;
    }
    if (this.busy) {
      return;
    }
    const level = this.following
      ? NotificationLevels.REGULAR
      : NotificationLevels.WATCHING_FIRST_POST;
    this.busy = true;
    try {
      await c.setNotification(level);
      this.levels = { ...this.levels, [c.id]: level };
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.busy = false;
    }
  }

  @action
  newPost() {
    if (!this.currentUser) {
      DiscourseURL.routeTo("/login");
      return;
    }
    this.composer.openNewTopic({ category: this.current?.category });
  }

  <template>
    {{#if this.show}}
      {{bodyClass "ig-studios-page"}}
      <section class="ig-st">
        <nav class="ig-st__list" aria-label={{t "list_title"}}>
          <h2 class="ig-st__list-title">{{t "list_title"}}</h2>
          <a
            href={{this.selfPath}}
            class="ig-st-row ig-st-row--all {{if this.onAll 'is-active'}}"
            aria-current={{if this.onAll "page"}}
            {{on "click" (fn this.pick "all")}}
          >
            <span class="ig-st-av ig-st-av--all" aria-hidden="true"></span>
            <span class="ig-st-row__text">
              <span class="ig-st-row__name">{{t "all"}}</span>
              <span class="ig-st-row__meta">{{this.allLine}}</span>
            </span>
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
                <span class="ig-st-row__meta">{{this.followingLine}}</span>
              </span>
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
              <Avatar @logo={{studio.logo}} @letter={{studio.letter}} />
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

        <div class="ig-st__main">
          {{#if this.current}}
            <header class="ig-st-hd">
              <span class="ig-st-hd__ring {{if this.current.news 'is-new'}}">
                <Avatar
                  @logo={{this.current.logo}}
                  @letter={{this.current.letter}}
                  @extra="ig-st-av--big"
                />
              </span>
              <div class="ig-st-hd__info">
                <div class="ig-st-hd__title">
                  <h1>{{this.current.name}}</h1>
                  <a
                    class="ig-st-hd__enter"
                    href={{this.current.category.url}}
                  >{{t "enter"}}</a>
                </div>
                <p class="ig-st-hd__stats">{{this.studioStats}}</p>
                {{#if this.studioBio}}
                  <p class="ig-st-hd__bio">{{this.studioBio}}</p>
                {{/if}}
              </div>
            </header>
            <div class="ig-st-hd__actions">
              <button
                type="button"
                class="ig-st-btn
                  {{if this.following 'ig-st-btn--grey' 'ig-st-btn--primary'}}"
                disabled={{this.busy}}
                {{on "click" this.toggleFollow}}
              >{{if this.following (t "followed") (t "follow")}}</button>
              <button
                type="button"
                class="ig-st-btn ig-st-btn--grey"
                {{on "click" this.newPost}}
              >{{t "post"}}</button>
              {{#if this.links.discord}}
                <a
                  class="ig-st-btn ig-st-btn--icon ig-st-btn--discord"
                  href={{this.links.discord}}
                  target="_blank"
                  rel="noopener noreferrer"
                  title="Discord"
                  aria-label="Discord"
                ></a>
              {{/if}}
              {{#if this.links.website}}
                <a
                  class="ig-st-btn ig-st-btn--icon ig-st-btn--web"
                  href={{this.links.website}}
                  target="_blank"
                  rel="noopener noreferrer"
                  title={{t "website"}}
                  aria-label={{t "website"}}
                ></a>
              {{/if}}
            </div>
          {{/if}}

          {{#if this.tabs.length}}
            <div
              class="ig-st-tabs {{if this.current 'ig-st-tabs--studio'}}"
              role="tablist"
            >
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
          {{else}}
            <h1 class="ig-st__heading">{{t "following_title"}}</h1>
          {{/if}}

          {{#if this.onAbout}}
            <div class="ig-st-about">
              {{#if this.studioBio}}
                <p>{{this.studioBio}}</p>
              {{/if}}
              <a href={{this.current.category.url}}>{{t "enter"}}</a>
            </div>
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
      </section>
    {{/if}}
  </template>

  isSel = (key) => this.sel === key;
}
