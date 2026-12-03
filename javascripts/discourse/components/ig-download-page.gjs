import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { service } from "@ember/service";
import bodyClass from "discourse/helpers/body-class";
import { i18n } from "discourse-i18n";
import { desktopApp } from "../lib/ig-desktop-app";

const REPO = "mohist-club/mohist-club-moaclab-desktop";
const RELEASES = `https://github.com/${REPO}/releases/latest`;
const API = `https://api.github.com/repos/${REPO}/releases/latest`;

function t(key, options) {
  return i18n(themePrefix(`ig.download.${key}`), options);
}

function detectPlatform() {
  const ua = navigator.userAgent || "";
  const platform =
    navigator.userAgentData?.platform || navigator.platform || "";
  if (/iPhone|iPad|iPod|Android/i.test(ua)) {
    return "mobile";
  }
  if (/Mac/i.test(platform) || /Macintosh/i.test(ua)) {
    return "macos";
  }
  if (/Win/i.test(platform) || /Windows/i.test(ua)) {
    return "windows";
  }
  return "other";
}

function sizeLabel(bytes) {
  return bytes ? `${Math.max(1, Math.round(bytes / 1048576))} MB` : "";
}

const FEATURES = ["tabs", "sidebar", "notify", "keys", "update", "light"];

// /download (ig-download-route-map.js): the Moaclab desktop client's page.
// The latest release (version, installers, sizes) comes from GitHub's API;
// without it the buttons lead to the release page, which lists the same
// files. The button for the visitor's own system comes first.
export default class IgDownloadPage extends Component {
  @service siteSettings;

  @tracked release = null;

  platform = detectPlatform();
  app = desktopApp();

  constructor() {
    super(...arguments);
    this.loadRelease();
  }

  async loadRelease() {
    try {
      const response = await fetch(API, {
        headers: { Accept: "application/vnd.github+json" },
      });
      if (!response.ok) {
        return;
      }
      const data = await response.json();
      const asset = (re) =>
        (data.assets || []).find((a) => re.test(a.name || "")) || null;
      if (!this.isDestroying && !this.isDestroyed) {
        this.release = {
          version: String(data.tag_name || "").replace(/^v/, ""),
          mac: asset(/\.dmg$/i),
          win: asset(/-setup\.exe$/i),
        };
      }
    } catch {
      // offline or rate-limited: the buttons open the release page
    }
  }

  get logo() {
    return (
      this.siteSettings.site_logo_small_url || this.siteSettings.site_logo_url
    );
  }

  get versionLabel() {
    return this.release?.version
      ? t("version", { version: this.release.version })
      : t("latest");
  }

  item(os) {
    const asset = os === "macos" ? this.release?.mac : this.release?.win;
    return {
      os,
      href: asset?.browser_download_url || RELEASES,
      label: t(os === "macos" ? "get_mac" : "get_win"),
      note: [
        t(os === "macos" ? "mac_note" : "win_note"),
        sizeLabel(asset?.size),
      ]
        .filter(Boolean)
        .join(" · "),
    };
  }

  // the visitor's system first
  get primary() {
    return this.item(this.platform === "windows" ? "windows" : "macos");
  }

  get secondary() {
    return this.item(this.platform === "windows" ? "macos" : "windows");
  }

  get isMobile() {
    return this.platform === "mobile";
  }

  get inClient() {
    return !!this.app;
  }

  get clientNote() {
    return t("in_client", { version: this.app?.version || "" });
  }

  get features() {
    return FEATURES.map((key) => ({
      key,
      title: t(`features.${key}.title`),
      body: t(`features.${key}.body`),
    }));
  }

  get releasesUrl() {
    return RELEASES;
  }

  <template>
    {{bodyClass "ig-download-page"}}
    <div class="ig-download">
      <section class="ig-download__hero">
        {{#if this.logo}}
          <div class="ig-download__icon">
            <img src={{this.logo}} alt="" />
          </div>
        {{/if}}
        <h1 class="ig-download__title">{{t "heading"}}</h1>
        <p class="ig-download__lead">{{t "lead"}}</p>

        {{#if this.inClient}}
          <p class="ig-download__notice">{{this.clientNote}}</p>
        {{else if this.isMobile}}
          <p class="ig-download__notice">{{t "mobile"}}</p>
        {{/if}}

        <div class="ig-download__actions">
          <a
            class="ig-download__btn ig-download__btn--primary ig-download__btn--{{this.primary.os}}"
            href={{this.primary.href}}
            rel="noopener"
          >
            <span class="ig-download__os" aria-hidden="true"></span>
            <span class="ig-download__btn-text">
              <strong>{{this.primary.label}}</strong>
              <small>{{this.primary.note}}</small>
            </span>
          </a>
          <a
            class="ig-download__btn ig-download__btn--{{this.secondary.os}}"
            href={{this.secondary.href}}
            rel="noopener"
          >
            <span class="ig-download__os" aria-hidden="true"></span>
            <span class="ig-download__btn-text">
              <strong>{{this.secondary.label}}</strong>
              <small>{{this.secondary.note}}</small>
            </span>
          </a>
        </div>
        <p class="ig-download__meta">
          {{this.versionLabel}}
          ·
          <a
            href={{this.releasesUrl}}
            target="_blank"
            rel="noopener noreferrer"
          >{{t "all_versions"}}</a>
        </p>
      </section>

      <section class="ig-download__preview" aria-hidden="true">
        <div class="ig-download__window">
          <div class="ig-download__side">
            <span class="ig-download__dots"><i></i><i></i><i></i></span>
            <span class="ig-download__row is-strong"></span>
            <span class="ig-download__row"></span>
            <span class="ig-download__row"></span>
            <span class="ig-download__row"></span>
            <span class="ig-download__label"></span>
            <span class="ig-download__row"></span>
            <span class="ig-download__row"></span>
            <span class="ig-download__row"></span>
          </div>
          <div class="ig-download__main">
            <div class="ig-download__tabs">
              <span class="is-active"></span>
              <span></span>
              <span></span>
            </div>
            <div class="ig-download__feed">
              <span class="ig-download__card"></span>
              <span class="ig-download__card"></span>
            </div>
          </div>
        </div>
      </section>

      <section class="ig-download__features">
        {{#each this.features as |feature|}}
          <div
            class="ig-download__feature ig-download__feature--{{feature.key}}"
          >
            <span class="ig-download__feature-ico" aria-hidden="true"></span>
            <h2>{{feature.title}}</h2>
            <p>{{feature.body}}</p>
          </div>
        {{/each}}
      </section>

      <section class="ig-download__install">
        <h2>{{t "install.title"}}</h2>
        <div class="ig-download__steps">
          <div>
            <h3>macOS</h3>
            <ol>
              <li>{{t "install.mac_1"}}</li>
              <li>{{t "install.mac_2"}}</li>
              <li>{{t "install.mac_3"}}</li>
            </ol>
          </div>
          <div>
            <h3>Windows</h3>
            <ol>
              <li>{{t "install.win_1"}}</li>
              <li>{{t "install.win_2"}}</li>
              <li>{{t "install.win_3"}}</li>
            </ol>
          </div>
        </div>
        <p class="ig-download__req">{{t "install.requirements"}}</p>
      </section>
    </div>
  </template>
}
