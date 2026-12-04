import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { htmlSafe } from "@ember/template";
import bodyClass from "discourse/helpers/body-class";
import { modifier } from "ember-modifier";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { NotificationLevels } from "discourse/lib/notification-levels";
import DiscourseURL from "discourse/lib/url";
import { clipboardCopy } from "discourse/lib/utilities";
import Category from "discourse/models/category";
import PermissionType from "discourse/models/permission-type";
import { i18n } from "discourse-i18n";

// A studio (a subcategory of the keyboard / keycap categories) as an
// Instagram profile header, above its posts:
//   ring + logo | name, stats, "<parent> · 工作室", description,
//                 Discord / website pills, "活跃成员包括 …"
//   关注 (blue) · 发帖 (grey) · share (square)
//   icon tabs: 帖子 (latest) · 作品 (tagged) · 热门 (top) · 关于 (about)
// Follow = Discourse's category notification level (watching first post),
// 发帖 = the native composer in this category, share = copy the link.
// 关于 shows the category's about topic in place of the grid; the links
// come from instagram_studio_links, the Works tag from
// instagram_studio_works_tag.
// @embedded: the same header as the content of the studios page
// (ig-studios-page.gjs): no page-wide body classes, the tabs report to
// @onTab instead of navigating, @tab (posts / works / top) is the active
// one; the host shows the grid below.

const MEMBER_PREVIEW = 3;
const HIGHLIGHTS_MAX = 8;
const studioCache = new Map();
const aboutCache = new Map();
let worksTagCheck = null; // { name, promise }: does the Works tag exist?

export function worksTagExists(name) {
  if (worksTagCheck?.name !== name) {
    worksTagCheck = {
      name,
      promise: ajax(`/tag/${encodeURIComponent(name)}/info.json`)
        .then(() => true)
        .catch(() => false),
    };
  }
  return worksTagCheck.promise;
}

// only plain web links are rendered (a setting could hold anything)
export function webUrl(value) {
  const text = String(value || "").trim();
  if (!/^https?:\/\//i.test(text)) {
    return null;
  }
  try {
    return new URL(text).href;
  } catch {
    return null;
  }
}

function hostOf(url) {
  try {
    return new URL(url).hostname.replace(/^www\./, "");
  } catch {
    return url;
  }
}

// the id of a category's "About the … category" topic (site categories
// carry only its URL, /t/<slug>/<id>)
export function aboutTopicId(category) {
  if (category?.topic_id) {
    return category.topic_id;
  }
  const match = String(category?.topic_url || "").match(/\/(\d+)\/?$/);
  return match ? parseInt(match[1], 10) : null;
}

export function studioLinks(categoryId) {
  const entries = Array.isArray(settings.instagram_studio_links)
    ? settings.instagram_studio_links
    : [];
  const entry = entries.find((item) =>
    [].concat(item?.category ?? []).some((id) => Number(id) === categoryId)
  );
  return entry || null;
}

export function studioParentIds() {
  const ids = String(settings.instagram_suggested_categories || "")
    .split("|")
    .map((v) => parseInt(v, 10))
    .filter((id) => id > 0);
  const explore = parseInt(settings.instagram_explore_category, 10);
  if (explore > 0) {
    ids.push(explore);
  }
  return ids;
}

export function isStudio(category) {
  return (
    !!settings.instagram_studio_profile &&
    !!category?.parent_category_id &&
    studioParentIds().includes(category.parent_category_id)
  );
}

function studioFromTopics(topics, userOf) {
  const seen = new Map();
  for (const topic of topics) {
    for (const poster of topic.posters || []) {
      const user = userOf(poster);
      if (user && user.id > 0 && !seen.has(user.id)) {
        seen.set(user.id, user);
      }
    }
  }
  const highlights = [
    ...topics.filter((t) => t.pinned && t.image_url),
    ...topics.filter((t) => !t.pinned && t.image_url),
  ]
    .slice(0, HIGHLIGHTS_MAX)
    .map((t) => ({
      title: t.title,
      url: `/t/${t.slug}/${t.id}`,
      image: t.image_url,
      pinned: !!t.pinned,
    }));
  return { members: [...seen.values()], highlights };
}

export default class IgStudioHeader extends Component {
  @service currentUser;
  @service composer;
  @service router;
  @service interfaceColor;
  @service discovery;

  @tracked level = this.args.category?.notification_level;
  @tracked members = null;
  @tracked highlights = null;
  @tracked copied = false;
  @tracked busy = false;
  @tracked aboutFor = null;
  @tracked aboutHtml = null;
  @tracked aboutLoading = false;
  @tracked worksAvailable = false;

  get category() {
    return this.args.category;
  }

  get embedded() {
    return !!this.args.embedded;
  }

  get show() {
    return this.embedded ? !!this.category : isStudio(this.category);
  }

  text(key, options) {
    return i18n(themePrefix(`ig.studio.${key}`), options);
  }

  // the category's background image (Discourse paints it on <body>); here
  // it becomes the hero's cover instead (see studio.scss)
  get coverUrl() {
    const light = this.category.uploaded_background?.url;
    const dark = this.category.uploaded_background_dark?.url;
    return (this.interfaceColor?.darkModeActive && dark) || light || null;
  }

  get coverStyle() {
    return this.coverUrl
      ? htmlSafe(`background-image: url("${encodeURI(this.coverUrl)}")`)
      : null;
  }

  get parent() {
    const id = this.category.parent_category_id;
    return this.category.parentCategory || Category.findById?.(id) || null;
  }

  get logoUrl() {
    return (
      this.category.uploaded_logo?.url ||
      this.category.uploaded_logo_dark?.url ||
      null
    );
  }

  get letter() {
    return (this.category.name || "·").trim().charAt(0);
  }

  get letterStyle() {
    return htmlSafe(`background: #${this.category.color || "8e8e8e"}`);
  }

  get topicCount() {
    return this.category.topic_count || 0;
  }

  get replyCount() {
    return Math.max(
      0,
      (this.category.post_count || 0) - (this.category.topic_count || 0)
    );
  }

  get description() {
    const html = this.category.description;
    return html ? htmlSafe(html) : null;
  }

  get links() {
    const entry = studioLinks(this.category.id);
    if (!entry) {
      return [];
    }
    const list = [];
    const discord = webUrl(entry.discord);
    if (discord) {
      list.push({
        key: "discord",
        url: discord,
        label: this.text("discord"),
      });
    }
    const website = webUrl(entry.website);
    if (website) {
      list.push({ key: "website", url: website, label: hostOf(website) });
    }
    return list;
  }

  get worksTag() {
    return String(settings.instagram_studio_works_tag || "").trim();
  }

  // the tab shows only once the tag exists (a missing tag's page is a 404)
  get worksUrl() {
    return this.worksTag && this.worksAvailable
      ? `/tags${this.category.url}/${encodeURIComponent(this.worksTag)}`
      : null;
  }

  checkWorksTag = modifier(() => {
    const name = this.worksTag;
    if (!this.show || !name) {
      return;
    }
    worksTagExists(name).then((exists) => {
      if (!this.isDestroying && !this.isDestroyed) {
        this.worksAvailable = exists;
      }
    });
  });

  // Discourse rewrites /tags/c/…/<name> to /<slug>/<id>: compare names
  get onWorks() {
    return (
      !!this.worksTag &&
      /^tags?\./.test(this.router.currentRouteName || "") &&
      this.discovery?.tag?.name === this.worksTag
    );
  }

  get aboutOpen() {
    return this.aboutFor === this.category.id;
  }

  get activeTab() {
    if (this.aboutOpen) {
      return "about";
    }
    if (this.embedded) {
      return this.args.tab || "posts";
    }
    if (this.onWorks) {
      return "works";
    }
    return this.onTop ? "top" : "posts";
  }

  get tabs() {
    const active = this.activeTab;
    const list = [
      { key: "posts", url: this.latestUrl, label: this.text("tab_posts") },
    ];
    if (this.worksUrl) {
      list.push({
        key: "works",
        url: this.worksUrl,
        label: this.text("tab_works"),
      });
    }
    list.push({ key: "top", url: this.topUrl, label: this.text("tab_top") });
    return list.map((tab) => ({ ...tab, active: tab.key === active }));
  }

  get following() {
    return (
      this.level === NotificationLevels.WATCHING ||
      this.level === NotificationLevels.WATCHING_FIRST_POST
    );
  }

  get followLabel() {
    return this.text(this.following ? "following" : "follow");
  }

  get canPost() {
    if (!this.currentUser) {
      return true; // leads to log-in
    }
    return this.category.permission === PermissionType.FULL;
  }

  get shareLabel() {
    return this.text(this.copied ? "copied" : "share");
  }

  get latestUrl() {
    return `${this.category.url}/l/latest`;
  }

  get topUrl() {
    return `${this.category.url}/l/top`;
  }

  get onTop() {
    return !this.onWorks && /top/i.test(this.router.currentRouteName || "");
  }

  // one equal column per tab (Instagram's evenly spread icons)
  get tabsStyle() {
    return htmlSafe(`--ig-studio-tabs: ${this.tabs.length + 1}`);
  }

  get membersPreview() {
    return (this.members || []).slice(0, MEMBER_PREVIEW);
  }

  get membersLine() {
    const list = this.members || [];
    if (!list.length) {
      return null;
    }
    const names = list
      .slice(0, 2)
      .map((u) => u.username)
      .join("、");
    const rest = list.length - 2;
    return rest > 0
      ? this.text("members_more", { names, count: rest })
      : this.text("members", { names });
  }

  // from the studio's latest topics: recent posters (newest first) and
  // highlights — pinned topics first, then the newest with an image. On the
  // studio's own Latest list that list is already on the page (core's
  // discovery service); otherwise it is fetched once per studio
  loadStudio = modifier(() => {
    if (!this.show) {
      return;
    }
    const id = this.category.id;
    let promise = studioCache.get(id);
    if (!promise) {
      const pageList = this.embedded ? null : this.discovery?.currentTopicList;
      const onPage =
        !this.onTop &&
        !this.onWorks &&
        (pageList?.category?.id === id ||
          pageList?.topics?.some((t) => t.category_id === id)) &&
        pageList.topics?.length
          ? pageList.topics
          : null;
      promise = onPage
        ? Promise.resolve(studioFromTopics(onPage, (poster) => poster.user))
        : ajax(`${this.category.url}/l/latest.json`).then((result) => {
            const users = new Map(
              (result?.users || []).map((user) => [user.id, user])
            );
            return studioFromTopics(
              result?.topic_list?.topics || [],
              (poster) => users.get(poster.user_id)
            );
          });
      promise = promise.catch(() => {
        studioCache.delete(id); // try again next visit
        return { members: [], highlights: [] };
      });
      studioCache.set(id, promise);
    }
    promise.then(({ members, highlights }) => {
      if (!this.isDestroying && !this.isDestroyed) {
        this.members = members;
        this.highlights = highlights;
      }
    });
  });

  highlightStyle(item) {
    return htmlSafe(`background-image: url("${encodeURI(item.image)}")`);
  }

  avatarUrl(user) {
    return user.avatar_template.replace("{size}", "64");
  }

  @action
  async toggleFollow() {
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
      await this.category.setNotification(level);
      this.level = level;
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.busy = false;
    }
  }

  @action
  post() {
    if (!this.currentUser) {
      DiscourseURL.routeTo("/login");
      return;
    }
    this.composer.openNewTopic({ category: this.category });
  }

  @action
  closeAbout() {
    this.aboutFor = null;
  }

  @action
  pickTab(key, event) {
    this.closeAbout();
    if (this.embedded) {
      event?.preventDefault();
      this.args.onTab?.(key);
    }
  }

  @action
  async openAbout() {
    const id = this.category.id;
    this.aboutFor = id;
    if (this.embedded) {
      this.args.onTab?.("about");
    }
    if (aboutCache.has(id)) {
      this.aboutHtml = aboutCache.get(id);
      return;
    }
    const fallback = this.category.description || null;
    this.aboutHtml = fallback;
    const topicId = aboutTopicId(this.category);
    if (!topicId) {
      return;
    }
    this.aboutLoading = true;
    try {
      const result = await ajax(`/t/${topicId}.json`);
      const cooked = result?.post_stream?.posts?.[0]?.cooked || fallback;
      aboutCache.set(id, cooked);
      if (this.aboutFor === id) {
        this.aboutHtml = cooked;
      }
    } catch {
      // keep the short description
    } finally {
      this.aboutLoading = false;
    }
  }

  get aboutContent() {
    return this.aboutHtml ? htmlSafe(this.aboutHtml) : null;
  }

  @action
  async share() {
    await clipboardCopy(
      new URL(this.category.url, window.location.origin).href
    );
    this.copied = true;
    setTimeout(() => {
      if (!this.isDestroying && !this.isDestroyed) {
        this.copied = false;
      }
    }, 2000);
  }

  <template>
    {{#if this.show}}
      {{#unless this.embedded}}
        {{bodyClass "ig-studio-page"}}
        {{#if this.coverUrl}}
          {{bodyClass "ig-studio-cover-page"}}
        {{/if}}
      {{/unless}}
      <section
        class="ig-studio
          {{if this.coverUrl 'ig-studio--cover'}}
          {{if this.embedded 'ig-studio--embedded'}}"
        {{this.loadStudio}}
        {{this.checkWorksTag}}
      >
        {{#if this.coverUrl}}
          <div class="ig-studio__cover" style={{this.coverStyle}}></div>
        {{/if}}
        <div class="ig-studio__top">
          <div class="ig-studio__ring">
            {{#if this.logoUrl}}
              <img
                class="ig-studio__avatar"
                src={{this.logoUrl}}
                alt={{this.category.name}}
              />
            {{else}}
              <span
                class="ig-studio__avatar ig-studio__avatar--letter"
                style={{this.letterStyle}}
              >{{this.letter}}</span>
            {{/if}}
          </div>

          <div class="ig-studio__info">
            <h1 class="ig-studio__name">{{this.category.name}}</h1>

            <ul class="ig-studio__stats">
              <li><b>{{this.topicCount}}</b>{{this.text "posts"}}</li>
              <li><b>{{this.replyCount}}</b>{{this.text "replies"}}</li>
              {{#if this.members.length}}
                <li><b>{{this.members.length}}</b>{{this.text
                    "active_members"
                  }}</li>
              {{/if}}
            </ul>

            <p class="ig-studio__label">
              {{#if this.parent}}
                <a class="ig-studio__parent" href={{this.parent.url}}>
                  {{this.parent.name}}
                </a>
                ·
              {{/if}}
              {{this.text "label"}}
            </p>
            {{#if this.description}}
              <div class="ig-studio__bio">{{this.description}}</div>
            {{/if}}
            {{#if this.links.length}}
              <div class="ig-studio__links">
                {{#each this.links as |link|}}
                  <a
                    class="ig-studio__link ig-studio__link--{{link.key}}"
                    href={{link.url}}
                    target="_blank"
                    rel="noopener noreferrer nofollow"
                  >
                    <span
                      class="ig-studio__link-icon ig-studio__link-icon--{{link.key}}"
                      aria-hidden="true"
                    ></span>
                    {{link.label}}
                  </a>
                {{/each}}
              </div>
            {{/if}}

            {{#if this.membersLine}}
              <div class="ig-studio__members">
                <span class="ig-studio__member-avatars" aria-hidden="true">
                  {{#each this.membersPreview as |user|}}
                    <img src={{this.avatarUrl user}} alt="" />
                  {{/each}}
                </span>
                <span>{{this.membersLine}}</span>
              </div>
            {{/if}}
          </div>
        </div>

        <div class="ig-studio__actions">
          <button
            type="button"
            class="ig-studio__btn
              {{if
                this.following
                'ig-studio__btn--grey'
                'ig-studio__btn--primary'
              }}"
            aria-pressed={{if this.following "true" "false"}}
            disabled={{this.busy}}
            {{on "click" this.toggleFollow}}
          >{{this.followLabel}}</button>
          {{#if this.canPost}}
            <button
              type="button"
              class="ig-studio__btn ig-studio__btn--grey"
              {{on "click" this.post}}
            >{{this.text "new_post"}}</button>
          {{/if}}
          <button
            type="button"
            class="ig-studio__btn ig-studio__btn--grey ig-studio__btn--icon
              {{if this.copied 'is-copied'}}"
            title={{this.shareLabel}}
            aria-label={{this.shareLabel}}
            {{on "click" this.share}}
          ></button>
        </div>

        {{#if this.highlights.length}}
          <div class="ig-studio__highlights">
            {{#each this.highlights as |item|}}
              <a
                class="ig-studio__highlight"
                href={{item.url}}
                title={{item.title}}
              >
                <span
                  class="ig-studio__highlight-ring
                    {{if item.pinned 'is-pinned'}}"
                >
                  <span
                    class="ig-studio__highlight-image"
                    style={{this.highlightStyle item}}
                  ></span>
                </span>
                <span class="ig-studio__highlight-label">{{item.title}}</span>
              </a>
            {{/each}}
          </div>
        {{/if}}

        <nav class="ig-studio__tabs" style={{this.tabsStyle}}>
          {{#each this.tabs as |tab|}}
            <a
              class="ig-studio__tab ig-studio__tab--{{tab.key}}
                {{if tab.active 'is-active'}}"
              href={{tab.url}}
              title={{tab.label}}
              aria-label={{tab.label}}
              aria-current={{if tab.active "page"}}
              {{on "click" (fn this.pickTab tab.key)}}
            >
              <span
                class="ig-studio__tab-icon ig-studio__tab-icon--{{tab.key}}"
                aria-hidden="true"
              ></span>
            </a>
          {{/each}}
          <button
            type="button"
            class="ig-studio__tab ig-studio__tab--about
              {{if this.aboutOpen 'is-active'}}"
            title={{this.text "tab_about"}}
            aria-label={{this.text "tab_about"}}
            aria-pressed={{if this.aboutOpen "true" "false"}}
            {{on "click" this.openAbout}}
          >
            <span
              class="ig-studio__tab-icon ig-studio__tab-icon--about"
              aria-hidden="true"
            ></span>
          </button>
        </nav>

        {{#if this.aboutOpen}}
          {{#unless this.embedded}}
            {{bodyClass "ig-studio-about-open"}}
          {{/unless}}
          <article class="ig-studio__about cooked">
            {{#if this.aboutContent}}
              {{this.aboutContent}}
            {{else if this.aboutLoading}}
              <div class="spinner small"></div>
            {{else}}
              <p class="ig-studio__about-empty">{{this.text "about_empty"}}</p>
            {{/if}}
          </article>
        {{/if}}
      </section>
    {{/if}}
  </template>
}
