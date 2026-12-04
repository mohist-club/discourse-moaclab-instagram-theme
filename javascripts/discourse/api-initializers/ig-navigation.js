import { ajax } from "discourse/lib/ajax";
import { apiInitializer } from "discourse/lib/api";
import Category from "discourse/models/category";
import { i18n } from "discourse-i18n";
import IgSearchModal from "../components/ig-search-modal";
import { isDesktopAppActive } from "../lib/ig-desktop-app";
import DiscourseURL from "discourse/lib/url";
import {
  isStudiosPath,
  setPendingStudio,
  studiosPath,
} from "../lib/ig-studios";

// Instagram desktop shell:
//  - a fixed Instagram left rail (#ig-rail): logo glyph, Home / Explore /
//    Messages / Search (or 工作室, instagram_studios_page) / Notifications /
//    Create / Profile, and a bottom
//    "More" button that opens a floating menu (like instagram.com)
//  - a "stories" tray at the top of the discovery feed
//  - a right column (current user, suggestions, footer)
export default apiInitializer((api) => {
  const siteSettings = api.container.lookup("service:site-settings");

  // Desktop or phone layout, from the class Discourse renders on <html>
  // (readable before the app renders, unlike site.mobileView, which must
  // not be read during initialization: discourse.static-viewport-
  // initialization)
  const desktopView = () =>
    !document.documentElement.classList.contains("mobile-view");

  // Everything that changes the page's layout is in place before the
  // browser first paints it: a class or a column added after the first
  // paint moves the whole page (layout shift, CLS in Core Web Vitals).
  //  - the shell's classes (settings only) are set right away;
  //  - the rest runs from a MutationObserver, whose callback comes after
  //    Discourse has written the DOM and before the browser paints it.
  const shellClasses = () => {
    const on = !isAdminPage() && desktopView();
    const body = document.body.classList;
    body.toggle("ig-desktop-shell", on && !!settings.instagram_desktop_shell);
    body.toggle(
      "ig-hide-header",
      on &&
        !!settings.instagram_desktop_shell &&
        !!settings.instagram_hide_header
    );
    body.toggle("ig-clean-feed", on && !!settings.instagram_clean_feed);
  };
  shellClasses();

  // Explore grid, Stories, right column and rail: idempotent, cheap when
  // nothing is missing (a few lookups), so safe to run on DOM changes
  const layout = () => {
    if (isAdminPage()) {
      return;
    }
    const site = api.container.lookup("service:site");
    const desktop = desktopView();

    // Explore: the configured category (and its subcategories) as a grid
    // of the feed's cards, so only with the card feed on
    const explore = !!settings.card_feed && isExplorePage(site);
    document.body.classList.toggle("ig-explore", explore);

    if (settings.instagram_desktop_shell && desktop) {
      const sections = document.querySelector(
        ".sidebar-wrapper .sidebar-sections"
      );
      if (sections && !sections.querySelector(`#${RAIL_ID}`)) {
        ensureRail(api, siteSettings);
        syncActive();
      }
      syncRailLogo(api);
    }

    // Stories only on the home page, as on instagram.com
    if (settings.instagram_stories && window.location.pathname === "/") {
      ensureStories(api);
    } else {
      document.querySelector(".ig-stories")?.remove();
    }

    // Explore, the studios page and private messages use the full width
    if (
      explore ||
      isStudiosPath() ||
      isMessagesPath() ||
      isDesktopAppActive()
    ) {
      document.querySelector(".ig-right")?.remove();
    } else if (
      settings.instagram_right_sidebar &&
      desktop &&
      wideEnough() &&
      // the desktop client's sidebar takes the width the column would need
      !isDesktopAppActive()
    ) {
      // below 1160px the column is hidden (right-sidebar.scss): don't
      // build it, fetch its data or load its images
      ensureRightSidebar(api, siteSettings);
    }
    // the grid only makes room for the column while it is there (a class,
    // not a :has() rule: :has on the page wrapper re-checks on every change)
    const hasColumn = !!document.querySelector(
      "#main-outlet-wrapper > .ig-right"
    );
    if (document.body.classList.contains("ig-rightcol") !== hasColumn) {
      document.body.classList.toggle("ig-rightcol", hasColumn);
    }
  };

  const ensure = () => {
    try {
      closeMorePanel();

      // admin pages stay Discourse-native: none of the theme's shell
      if (isAdminPage()) {
        document.getElementById(RAIL_ID)?.remove();
        document.querySelector(".ig-stories")?.remove();
        document.querySelector(".ig-right")?.remove();
        document.body.classList.remove(
          "ig-desktop-shell",
          "ig-hide-header",
          "ig-clean-feed",
          "ig-rightcol",
          "ig-explore"
        );
        return;
      }
      shellClasses();
      layout();
      syncActive();
    } catch {
      // never let decoration break navigation
    }
  };

  api.onPageChange(ensure);
  // the system colour mode changed: swap the rail logo to match
  window
    .matchMedia?.("(prefers-color-scheme: dark)")
    ?.addEventListener?.("change", () => syncRailLogo(api));
  // widened past 1160px: the right column now has room
  rightColumnQuery()?.addEventListener?.("change", (event) => {
    if (event.matches) {
      ensure();
    }
  });

  // Before each paint: the first render of a page (and the sidebar when
  // Discourse re-renders it, e.g. widening the window past the hamburger
  // breakpoint) gets its layout in the same frame
  const anyLayout =
    settings.instagram_desktop_shell ||
    settings.instagram_stories ||
    settings.instagram_right_sidebar ||
    settings.card_feed;
  if (anyLayout) {
    new MutationObserver(() => {
      try {
        layout();
      } catch {
        // never let decoration break the page
      }
    }).observe(document.body, { childList: true, subtree: true });
  }
});

// the right column's breakpoint (scss/right-sidebar.scss)
let rightColumnMql;
function rightColumnQuery() {
  rightColumnMql ||= window.matchMedia?.("(min-width: 1160px)");
  return rightColumnMql;
}

function wideEnough() {
  return rightColumnQuery()?.matches ?? true;
}

const RAIL_ID = "ig-rail";

function isAdminPage() {
  return (
    window.location.pathname.startsWith("/admin") ||
    document.body.classList.contains("admin-interface")
  );
}

// A rail logo image's light and dark files; syncRailLogo picks one
function setLogoSources(img, light, dark) {
  img.dataset.igLight = light;
  if (dark) {
    img.dataset.igDark = dark;
  }
}

// The rail logo follows Discourse's colour mode: the dark files (logo dark,
// logo small dark) while dark mode is on, whether forced or from the system
function syncRailLogo(api) {
  const images = document.querySelectorAll(`#${RAIL_ID} img[data-ig-dark]`);
  if (!images.length) {
    return;
  }
  const dark = !!api.container.lookup("service:interface-color")
    ?.darkModeActive;
  images.forEach((img) => {
    const src = dark ? img.dataset.igDark : img.dataset.igLight;
    if (src && img.getAttribute("src") !== src) {
      img.setAttribute("src", src);
    }
  });
}

function ensureRail(api, siteSettings) {
  const sections = document.querySelector(".sidebar-wrapper .sidebar-sections");
  if (!sections) {
    return;
  }
  if (sections.querySelector(`#${RAIL_ID}`)) {
    return;
  }

  const user = api.getCurrentUser();
  const u = user?.username;
  const rail = document.createElement("div");
  rail.id = RAIL_ID;

  // Logo row: collapsed it shows the small logo at nav-icon size; expanded
  // it crossfades to the full logo (its text part) — or, when the site has
  // no separate full logo, shows the site title as the row's label.
  const logo = document.createElement("a");
  logo.href = "/";
  const title = siteSettings?.title || "Moaclab";
  const smallUrl = siteSettings?.site_logo_small_url;
  const fullUrl = siteSettings?.site_logo_url;
  // the dark versions, when the site has them (logo dark / logo small dark)
  const smallDarkUrl = siteSettings?.site_logo_small_dark_url;
  const fullDarkUrl = siteSettings?.site_logo_dark_url;
  const useFull = !!fullUrl && fullUrl !== smallUrl;
  logo.className = `ig-logo ${useFull ? "ig-logo--full" : "ig-logo--text"}`;
  logo.setAttribute("aria-label", title);

  const glyph = document.createElement("span");
  glyph.className = "ig-logo-glyph";
  if (smallUrl || fullUrl) {
    const img = document.createElement("img");
    img.src = smallUrl || fullUrl;
    setLogoSources(img, smallUrl || fullUrl, smallDarkUrl || fullDarkUrl);
    img.alt = "";
    img.width = img.height = 28; // drawn at 28px (sidebar.scss)
    img.decoding = "async";
    glyph.append(img);
  } else {
    glyph.classList.add("ig-logo-glyph--letter");
    glyph.textContent = title.trim().charAt(0).toUpperCase();
  }
  logo.append(glyph);

  const word = document.createElement("span");
  word.className = "ig-logo-word";
  if (useFull) {
    const img = document.createElement("img");
    img.src = fullUrl;
    setLogoSources(img, fullUrl, fullDarkUrl);
    img.alt = "";
    img.decoding = "async";
    // the file's own size as width / height (the CSS draws it 40px tall,
    // width auto): an explicitly sized image
    img.addEventListener(
      "load",
      () => {
        img.width = img.naturalWidth;
        img.height = img.naturalHeight;
      },
      { once: true }
    );
    word.append(img);
  } else {
    word.textContent = title;
  }
  logo.append(word);
  rail.append(logo);

  // primary nav, Instagram order: Home, Explore (Reels slot), Messages,
  // Search, Notifications, Create, Profile. With instagram_studios_page,
  // Search's slot opens the studios page instead.
  const nav = document.createElement("nav");
  nav.className = "ig-rail-nav";
  nav.setAttribute("aria-label", "navigation");

  const items = [
    { key: "home", href: "/", icon: "home", label: railLabel("home") },
    // 我的关注: the studios page's merged feed of the followed categories
    ...(u && studiosPath()
      ? [
          {
            key: "following",
            href: `${studiosPath()}?studio=following`,
            icon: "following",
            label: railLabel("following"),
          },
        ]
      : []),
    {
      key: "explore",
      href: exploreHref(api.container.lookup("service:site")),
      icon: "explore",
      label: railLabel("explore"),
    },
    {
      key: "messages",
      href: u ? `/u/${u}/messages` : "/login",
      icon: "messages",
      label: railLabel("messages"),
    },
    studiosPath()
      ? {
          key: "studios",
          href: studiosPath(),
          icon: "studios",
          label: railLabel("studios"),
        }
      : {
          key: "search",
          href: "/search",
          icon: "search",
          label: railLabel("search"),
        },
    {
      key: "activity",
      href: u ? `/u/${u}/notifications` : "/login",
      icon: "activity",
      label: railLabel("activity"),
    },
    {
      key: "create",
      href: "/new-topic",
      icon: "create",
      label: railLabel("create"),
    },
    {
      key: "profile",
      href: u ? `/u/${u}/summary` : "/login",
      avatar: user?.avatar_template?.replace("{size}", "48"),
      icon: "profile",
      label: railLabel("profile"),
    },
  ];

  const desktop = isDesktopAppActive();
  if (desktop) {
    // the desktop client's sidebar: 首页, 我的关注, 搜索 (a dialog), 消息, then
    // the 板块 links (desktop_app_sidebar_links); notifications are in the
    // tab bar, the profile in the account row
    desktopAppNav(api, items).forEach((el) => nav.append(el));
  } else {
    for (const it of items) {
      nav.append(railLink(it));
    }
  }
  rail.append(nav);

  const site = api.container.lookup("service:site");
  if (desktop) {
    rail.append(desktopAppBoards());
  }

  // bottom group, like Instagram's "More" + "Also from Meta":
  //   更多       -> account menu (settings, activity, bookmarks, sign out)
  //   社区与工具 -> 活动 / 资源 categories, then the sidebar's tools section
  // The desktop client's sidebar ends in one account row instead (avatar,
  // name, the More menu on click); its tools are already listed above.
  appCategories(site);
  const foot = document.createElement("div");
  foot.className = "ig-rail-foot";
  if (desktop) {
    foot.append(desktopAppAccount(user, api));
  } else {
    foot.append(
      menuButton("more", "menu", () => accountGroups(user, api)),
      menuButton("apps", "apps", () => toolGroups(site))
    );
  }
  rail.append(foot);

  sections.prepend(rail);
}

function railLink(it) {
  const a = document.createElement("a");
  a.className = "ig-rail-link";
  a.href = it.href;
  a.dataset.key = it.key;

  const ico = document.createElement("span");
  if (it.avatar) {
    ico.className = "ig-rail-ico ig-rail-ico--avatar";
    const img = document.createElement("img");
    img.src = it.avatar;
    img.alt = "";
    ico.append(img);
  } else {
    ico.className = `ig-rail-ico ig-rail-ico--${it.icon}`;
  }

  const label = document.createElement("span");
  label.className = "ig-rail-label";
  label.textContent = it.label;

  a.append(ico, label);
  return a;
}

// ---- desktop client sidebar (design A) ----
function desktopAppNav(api, items) {
  const byKey = Object.fromEntries(items.map((it) => [it.key, it]));
  const button = (key, icon, label, onClick) => {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "ig-rail-link ig-app-action";
    btn.dataset.key = key;
    btn.innerHTML = `<span class="ig-rail-ico ig-rail-ico--${icon}"></span><span class="ig-rail-label"></span>`;
    btn.querySelector(".ig-rail-label").textContent = label;
    btn.addEventListener("click", onClick);
    return btn;
  };
  // 新话题 sits in the tab bar (ig-desktop-toolbar.gjs) at all times
  return [
    railLink(byKey.home),
    ...(byKey.following ? [railLink(byKey.following)] : []),
    button("app-search", "search", t("desktop_app.search"), () => {
      if (!document.querySelector(".ig-search-modal")) {
        api.container.lookup("service:modal")?.show(IgSearchModal);
      }
    }),
    railLink(byKey.messages),
  ];
}

// "名称=链接" entries; "studios" is the studios page
function desktopAppBoardLinks() {
  return String(settings.desktop_app_sidebar_links || "")
    .split("|")
    .map((entry) => {
      const i = entry.indexOf("=");
      const label = (i > 0 ? entry.slice(0, i) : "").trim();
      let href = (i > 0 ? entry.slice(i + 1) : entry).trim();
      let studios = false;
      if (href === "studios") {
        href = studiosPath();
        studios = true;
      }
      return href && label ? { href, label, studios } : null;
    })
    .filter(Boolean);
}

function desktopAppBoards() {
  const wrap = document.createElement("div");
  wrap.className = "ig-app-sections";
  const links = desktopAppBoardLinks().map((it) => ({
    ...it,
    nativeIcon: it.studios
      ? null
      : document.querySelector(
          `.sidebar-wrapper a.sidebar-section-link[href="${CSS.escape(
            it.href
          )}"] .sidebar-section-link-prefix`
        ),
  }));
  if (links.length) {
    wrap.append(desktopAppSection(t("desktop_app.boards"), links));
  }
  return wrap;
}

function desktopAppSection(title, items) {
  const section = document.createElement("div");
  section.className = "ig-app-section";
  const heading = document.createElement("div");
  heading.className = "ig-app-section__title";
  heading.textContent = title;
  section.append(heading);
  for (const it of items) {
    const a = document.createElement("a");
    a.className = "ig-rail-link ig-rail-link--sub";
    a.href = it.href;
    const ico = document.createElement("span");
    ico.className = it.studios
      ? "ig-rail-ico ig-rail-ico--studios"
      : "ig-more-native-ico";
    ico.setAttribute("aria-hidden", "true");
    if (it.nativeIcon) {
      ico.append(it.nativeIcon.cloneNode(true));
    }
    const label = document.createElement("span");
    label.className = "ig-rail-label";
    label.textContent = it.label;
    a.append(ico, label);
    section.append(a);
  }
  return section;
}

// ---- floating menus (Instagram-style "More" panel) ----
let morePanelCleanup = null;

function menuButton(key, icon, groups) {
  const btn = document.createElement("button");
  btn.type = "button";
  btn.className = "ig-rail-link ig-rail-menu-btn";
  btn.dataset.key = key;
  btn.setAttribute("aria-haspopup", "menu");
  btn.setAttribute("aria-expanded", "false");
  btn.innerHTML = `<span class="ig-rail-ico ig-rail-ico--${icon}"></span><span class="ig-rail-label">${railLabel(
    key
  )}</span>`;
  bindMenu(btn, groups);
  return btn;
}

function bindMenu(btn, groups) {
  btn.addEventListener("click", (event) => {
    event.stopPropagation();
    const wasOpen = btn.getAttribute("aria-expanded") === "true";
    closeMorePanel();
    if (!wasOpen) {
      openMorePanel(groups(), btn);
    }
  });
}

// the client sidebar's account row: avatar · name · username, opening the
// account (More) menu; signed out, a Log in row
function desktopAppAccount(user, api) {
  if (!user) {
    const a = railLink({
      key: "login",
      href: "/login",
      icon: "profile",
      label: t("menu.log_in"),
    });
    a.classList.add("ig-app-account");
    return a;
  }
  const btn = document.createElement("button");
  btn.type = "button";
  btn.className = "ig-rail-link ig-rail-menu-btn ig-app-account";
  btn.dataset.key = "account";
  btn.setAttribute("aria-haspopup", "menu");
  btn.setAttribute("aria-expanded", "false");

  const ico = document.createElement("span");
  ico.className = "ig-rail-ico ig-rail-ico--avatar";
  const img = document.createElement("img");
  img.src = user.avatar_template?.replace("{size}", "48") || "";
  img.alt = "";
  ico.append(img);

  const label = document.createElement("span");
  label.className = "ig-rail-label ig-app-account__name";
  const name = (user.name || "").trim();
  label.textContent = name || user.username;
  if (name && name !== user.username) {
    const sub = document.createElement("span");
    sub.className = "ig-app-account__sub";
    sub.textContent = ` · ${user.username}`;
    label.append(sub);
  }

  const chevron = document.createElement("span");
  chevron.className = "ig-app-account__chevron";
  chevron.setAttribute("aria-hidden", "true");

  btn.append(ico, label, chevron);
  bindMenu(btn, () => accountGroups(user, api));
  return btn;
}

// More: settings, invite, your activity, saved, all categories, dark mode,
// admin (staff), log out — each the native Discourse page or action
function accountGroups(user, api) {
  const interfaceColor = api.container.lookup("service:interface-color");
  const darkMode = interfaceColor?.selectorAvailable
    ? {
        icon: "moon",
        label: t("menu.dark_mode"),
        toggle: true,
        checked: () => !!interfaceColor.darkModeActive,
        // Discourse's own colour-mode switch (cookie + stylesheet flip)
        onToggle: () => {
          interfaceColor.darkModeActive
            ? interfaceColor.forceLightMode()
            : interfaceColor.forceDarkMode();
          syncRailLogo(api);
        },
      }
    : null;
  const allCategories = {
    href: "/categories",
    icon: "grid",
    label: t("menu.categories"),
  };

  if (!user) {
    return [
      [
        { href: "/login", icon: "profile", label: t("menu.log_in") },
        { href: "/signup", icon: "create", label: t("menu.sign_up") },
      ],
      [allCategories, darkMode].filter(Boolean),
    ];
  }
  return [
    [
      { href: "/my/preferences", icon: "settings", label: t("menu.settings") },
      user.can_invite_to_forum
        ? { href: "/new-invite", icon: "share", label: t("menu.invite") }
        : null,
      { href: "/my/activity", icon: "history", label: t("menu.your_activity") },
      {
        href: "/my/activity/bookmarks",
        icon: "bookmark",
        label: t("menu.saved"),
      },
      allCategories,
      darkMode,
      user.staff
        ? { href: "/admin", icon: "shield", label: t("menu.admin") }
        : null,
    ].filter(Boolean),
    [
      {
        label: t("menu.log_out"),
        // Discourse's own sign-out (same call as the user menu)
        onClick: () => user.destroySession(),
      },
    ],
  ];
}

// The sidebar section named in instagram_tools_section (服务: Typing,
// 图纸预览, 团购 …), read live so labels, links and icons stay whatever the
// sidebar says. Shared by the 社区与工具 menu and the right-column module.
function toolLinks() {
  const name = String(settings.instagram_tools_section || "").trim();
  const sections = [
    ...document.querySelectorAll(
      ".sidebar-wrapper .sidebar-section-wrapper, .sidebar-wrapper .sidebar-section"
    ),
  ];
  const section = sections.find(
    (sec) =>
      sec
        .querySelector(".sidebar-section-header-text, .sidebar-section-header")
        ?.textContent.trim() === name
  );
  const anchors = section
    ? [...section.querySelectorAll("a.sidebar-section-link")]
    : [];
  const links = linkItems(anchors, new Set());
  // the admin sidebar does not render the section: keep the last one seen
  if (links.length) {
    lastToolLinks = links;
  }
  return { name, links: links.length ? links : lastToolLinks };
}

let lastToolLinks = [];

function linkItems(anchors, seen) {
  const items = [];
  for (const link of anchors) {
    const href = link.getAttribute("href");
    if (!href || seen.has(href)) {
      continue;
    }
    seen.add(href);
    items.push({
      href,
      nativeIcon: link.querySelector(".sidebar-section-link-prefix"),
      label: (
        link.querySelector(".sidebar-section-link-content-text")?.textContent ||
        link.textContent ||
        ""
      ).trim(),
    });
  }
  return items;
}

// 社区与工具: the 活动 / 资源 category entries first, then the tools
// section; if the site has no such section, every native sidebar link
// instead, so nothing becomes unreachable
function toolGroups(site) {
  const cats = appCategoryItems(site);
  const seen = new Set(["/", ...cats.map((it) => it.href)]);
  const { links } = toolLinks();
  const rest = links.length
    ? links.filter((it) => !seen.has(it.href))
    : linkItems(
        document.querySelectorAll(
          ".sidebar-wrapper .sidebar-sections a.sidebar-section-link"
        ),
        seen
      );
  return [cats, rest].filter((group) => group.length);
}

// Category entries of the 社区与工具 menu: the IDs in
// instagram_apps_categories (default 5|9 = /c/event/5, /c/resources/9). Empty: categories whose slug or
// name is event(s) / resources / 活动 / 资源. A configured ID the browser has
// not loaded yet (lazily loaded categories) is fetched once, when the rail
// is built, so it is ready before the menu opens.
const DEFAULT_APP_CATEGORY_KEYS = [
  ["event", "events", "activities", "活动"],
  ["resources", "资源"],
];
let appCategoriesPromise = null;
let appCategoryList = [];

function appCategoryIds() {
  return String(settings.instagram_apps_categories || "")
    .split("|")
    .map((v) => parseInt(v, 10))
    .filter((id) => id > 0);
}

function appCategories(site) {
  appCategoriesPromise ||= resolveAppCategories(site)
    .catch(() => [])
    .then((list) => {
      appCategoryList = list;
      // nothing found by slug because categories were not loaded yet: try
      // again next build (ids from the setting were looked up: keep that)
      if (!list.length && !appCategoryIds().length) {
        appCategoriesPromise = null;
      }
      return list;
    });
  return appCategoriesPromise;
}

async function resolveAppCategories(site) {
  const ids = appCategoryIds();
  if (!ids.length) {
    const categories = site?.categories || [];
    return DEFAULT_APP_CATEGORY_KEYS.map((keys) =>
      categories.find(
        (c) =>
          keys.includes(c.slug?.toLowerCase()) || keys.includes(c.name?.trim())
      )
    ).filter(Boolean);
  }
  const found = await Promise.all(
    ids.map(async (id) => {
      const known = findCategory(site, id);
      // every visible category is in the browser unless the site loads
      // them lazily: an unknown id then needs no request
      if (known || !site?.lazy_load_categories) {
        return known || null;
      }
      try {
        const result = await ajax(`/c/${id}/show.json`);
        return result?.category || null;
      } catch {
        return null;
      }
    })
  );
  return found.filter(Boolean);
}

function appCategoryItems(site) {
  // categories loaded since the rail was built: prefer the live record
  return appCategoryList
    .map((c) => findCategory(site, c.id) || c)
    .filter((c) => c?.id)
    .map((c) => {
      const href = c.url || categoryUrl(c, null);
      return {
        href,
        label: (c.name || "").trim() || `#${c.id}`,
        nativeIcon: categoryIcon(c, href),
      };
    });
}

// the category's own sidebar icon when the sidebar lists it, else a square
// in the category colour, as the native sidebar draws it
function categoryIcon(category, href) {
  const native = document.querySelector(
    `.sidebar-wrapper a.sidebar-section-link[href="${CSS.escape(
      href
    )}"] .sidebar-section-link-prefix`
  );
  if (native) {
    return native;
  }
  const prefix = document.createElement("span");
  prefix.className = "sidebar-section-link-prefix";
  const square = document.createElement("span");
  square.className = "prefix-span";
  const color = /^[0-9a-f]{3,6}$/i.test(category.color || "")
    ? `#${category.color}`
    : "var(--ig-muted)";
  square.style.background = color;
  prefix.append(square);
  return prefix;
}

function openMorePanel(groups, anchor) {
  const panel = document.createElement("div");
  panel.className = "ig-more-panel";
  panel.setAttribute("role", "menu");

  for (const group of groups) {
    if (!group.length) {
      continue;
    }
    const g = document.createElement("div");
    g.className = "ig-more-group";
    for (const it of group) {
      const el = document.createElement(it.href ? "a" : "button");
      el.className = "ig-more-item";
      el.setAttribute("role", "menuitem");
      if (it.href) {
        el.href = it.href;
      } else if (it.toggle) {
        // a switch: flips in place, the menu stays open
        el.type = "button";
        el.setAttribute("role", "menuitemcheckbox");
        el.classList.add("ig-more-item--toggle");
        const sync = () =>
          el.setAttribute("aria-checked", String(!!it.checked()));
        sync();
        el.addEventListener("click", () => {
          it.onToggle();
          sync();
        });
      } else {
        el.type = "button";
        el.addEventListener("click", () => {
          closeMorePanel();
          it.onClick?.();
        });
      }
      if (it.nativeIcon) {
        const ico = document.createElement("span");
        ico.className = "ig-more-native-ico";
        ico.append(it.nativeIcon.cloneNode(true));
        el.append(ico);
      } else if (it.icon) {
        const ico = document.createElement("span");
        ico.className = `ig-rail-ico ig-rail-ico--${it.icon}`;
        el.append(ico);
      }
      const text = document.createElement("span");
      text.textContent = it.label;
      el.append(text);
      if (it.toggle) {
        const sw = document.createElement("span");
        sw.className = "ig-more-switch";
        sw.setAttribute("aria-hidden", "true");
        el.append(sw);
      }
      g.append(el);
    }
    panel.append(g);
  }
  if (!panel.childElementCount) {
    return;
  }

  document.body.append(panel);

  // open above the button, left-aligned with the rail
  const r = anchor.getBoundingClientRect();
  panel.style.left = `${Math.max(8, r.left)}px`;
  panel.style.bottom = `${Math.max(8, window.innerHeight - r.top + 8)}px`;

  anchor.classList.add("active");
  anchor.setAttribute("aria-expanded", "true");

  const onPointer = (event) => {
    if (!panel.contains(event.target) && !anchor.contains(event.target)) {
      closeMorePanel();
    }
  };
  const onKey = (event) => {
    if (event.key === "Escape") {
      closeMorePanel();
      anchor.focus();
    }
  };
  const onClick = (event) => {
    if (event.target.closest("a")) {
      closeMorePanel();
    }
  };
  document.addEventListener("pointerdown", onPointer);
  document.addEventListener("keydown", onKey);
  panel.addEventListener("click", onClick);

  morePanelCleanup = () => {
    document.removeEventListener("pointerdown", onPointer);
    document.removeEventListener("keydown", onKey);
    panel.remove();
    anchor.classList.remove("active");
    anchor.setAttribute("aria-expanded", "false");
  };
}

function closeMorePanel() {
  morePanelCleanup?.();
  morePanelCleanup = null;
}

function railQueryLinkMatches(hrefPath) {
  return [...document.querySelectorAll("#ig-rail a.ig-rail-link")].some(
    (other) => {
      const [p, q] = (other.getAttribute("href") || "").split("?");
      return q && p === hrefPath && window.location.search === `?${q}`;
    }
  );
}

// the studios page swaps ?studio= in place (history.replaceState)
window.addEventListener("ig:rail-sync", () => syncActive());

// rail links to the studios page (工作室, 我的关注 = ?studio=following):
// on the page they only switch its list; from elsewhere the pick rides
// along, since the router drops ?studio=
document.addEventListener(
  "click",
  (event) => {
    if (event.defaultPrevented || event.button !== 0) {
      return;
    }
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) {
      return;
    }
    const a = event.target.closest?.("#ig-rail a.ig-rail-link");
    const path = studiosPath();
    const [hrefPath, hrefQuery] = (a?.getAttribute("href") || "").split("?");
    if (!a || !path || hrefPath !== path) {
      return;
    }
    const studio = new URLSearchParams(hrefQuery || "").get("studio") || "";
    if (window.location.pathname.replace(/\/$/, "") === path) {
      event.preventDefault();
      event.stopPropagation();
      window.dispatchEvent(
        new CustomEvent("ig:studios-pick", { detail: studio || "all" })
      );
    } else if (studio) {
      event.preventDefault();
      event.stopPropagation();
      setPendingStudio(studio);
      DiscourseURL.routeTo(path);
    }
  },
  true
);

function syncActive() {
  const path = window.location.pathname;
  const explore = document.body.classList.contains("ig-explore");
  document.querySelectorAll("#ig-rail a.ig-rail-link").forEach((a) => {
    const href = a.getAttribute("href");
    if (!href || href === "/login") {
      a.classList.remove("active");
      return;
    }
    if (a.querySelector(".ig-rail-ico--explore") && exploreCategoryId()) {
      a.classList.toggle("active", explore);
      return;
    }
    // a link with a query (我的关注: studios page ?studio=following) is
    // active only with that query; the plain link then steps aside
    const [hrefPath, hrefQuery] = href.split("?");
    let active = href === "/" ? path === "/" : path.startsWith(hrefPath);
    if (hrefQuery) {
      active = active && window.location.search === `?${hrefQuery}`;
    } else if (active && railQueryLinkMatches(hrefPath)) {
      active = false;
    }
    a.classList.toggle("active", active);
  });
}

// ---- Explore: one category (instagram_explore_category) as Instagram's
// Explore grid. The rail opens its topic list (/l/latest, so a category
// set to show subcategories first still lists topics).
function exploreCategoryId() {
  return parseInt(settings.instagram_explore_category, 10) || 0;
}

function findCategory(site, id) {
  return (
    (site?.categories || []).find((c) => c.id === id) ||
    Category.findById?.(id) ||
    null
  );
}

function exploreHref(site) {
  const id = exploreCategoryId();
  if (!id) {
    return "/categories";
  }
  const category = findCategory(site, id);
  return category?.url ? `${category.url}/l/latest` : `/c/${id}/l/latest`;
}

// a topic list of the explore category or one of its subcategories
function isExplorePage(site) {
  const id = exploreCategoryId();
  // /c/… and a tag within a category, /tags/c/…/<tag> (a studio's Works)
  const match = window.location.pathname.match(/^\/(tags\/)?c\/(.+)$/);
  // a subcategories page lists categories, not topics (the studios page)
  if (!id || !match || /\/subcategories\/?$/.test(match[2])) {
    return false;
  }
  // /c/<parent>/<slug>/<id>[/l/<filter>|/none|/all]: the last number
  let path = match[2].split("/l/")[0];
  if (match[1]) {
    path = path.replace(/\/[^/]+\/?$/, ""); // the tag
  }
  const current = parseInt(
    path
      .split("/")
      .filter((part) => /^\d+$/.test(part))
      .pop(),
    10
  );
  if (!current) {
    return false;
  }
  return (
    current === id || findCategory(site, current)?.parent_category_id === id
  );
}

function isDiscovery() {
  const onList = document.querySelector("#main-outlet .topic-list");
  const inTopic = [...document.body.classList].some((c) =>
    c.startsWith("archetype-")
  );
  return !!onList && !inTopic;
}

// ---- shared: the latest-topics list (stories + studio recency) ----
const FEED_TTL = 2 * 60 * 1000;
let latestPromise = null;
let latestAt = 0;

function loadLatest() {
  if (!latestPromise || Date.now() - latestAt > FEED_TTL) {
    latestAt = Date.now();
    latestPromise = ajax("/latest.json").catch(() => null);
  }
  return latestPromise;
}

// ---- Stories: the studios updated most recently (Instagram's tray) ----
// One ring per studio (a subcategory of the categories in
// instagram_suggested_categories), newest update first: the time of its
// newest topic, from one request for the parents' category lists (each
// studio comes with its latest topics). At least STORY_MIN rings — studios
// without posts top the tray up, most posts first — and at most STORY_MAX.
// A ring opens the studio's page; opened rings turn grey like Instagram's
// "seen" (remembered only in this browser) and light up again when the
// studio has something newer.
const STORY_MIN = 7;
// topic lists whose tray was dropped (no studios, or the request failed):
// without this the MutationObserver would build the tray again as soon as
// it is removed, fetch again and remove it again, forever
const storiesDropped = new WeakSet();
const STORY_MAX = 10;
const SEEN_KEY = "ig-stories-seen";

function ensureStories(api) {
  const existing = document.querySelector(".ig-stories");
  const list = isDiscovery()
    ? document.querySelector("#main-outlet .topic-list")
    : null;

  if (!list || storiesDropped.has(list)) {
    existing?.remove();
    return;
  }
  if (existing && existing.nextElementSibling === list) {
    return;
  }
  existing?.remove();

  const tray = document.createElement("section");
  tray.className = "ig-stories";
  tray.setAttribute("aria-label", t("stories.label"));

  const track = document.createElement("div");
  track.className = "ig-stories__track";
  tray.append(track);

  const prev = storyNav("prev", -1, track);
  const next = storyNav("next", 1, track);
  tray.append(prev, next);

  const syncNav = () => {
    const max = track.scrollWidth - track.clientWidth;
    prev.hidden = track.scrollLeft <= 1;
    next.hidden = track.scrollLeft >= max - 1;
  };
  track.addEventListener("scroll", syncNav, { passive: true });
  prev.hidden = next.hidden = true;

  list.parentElement.insertBefore(tray, list);

  const site = api.container.lookup("service:site");
  const me = api.getCurrentUser()?.username || null;
  let shown = "";

  // replace the tray's contents (unseen first, newest first — Instagram's
  // order); skipped when nothing changed, so a refresh never flickers
  const render = (items) => {
    if (!tray.isConnected) {
      return;
    }
    const seen = readSeen();
    const ordered = [
      ...items.filter((i) => !seen.has(i.postId)),
      ...items.filter((i) => seen.has(i.postId)),
    ];
    const key = ordered.map((i) => i.postId).join("|");
    if (key === shown) {
      return;
    }
    shown = key;
    track.replaceChildren(
      ...ordered.map((item, index) =>
        storyNode({ ...item, seen: seen.has(item.postId) }, index)
      )
    );
    syncNav();
  };

  // 1. at once: this tab's last tray, else grey placeholders
  const cached = readStoryCache(me);
  if (cached?.items.length) {
    render(cached.items);
  } else {
    track.replaceChildren(...storySkeleton());
  }
  if (cached && Date.now() - cached.at < STUDIOS_TTL) {
    return;
  }

  // 2. then fresh data
  loadStudioStories(site)
    .then((items) => {
      if (!items.length) {
        storiesDropped.add(list);
        tray.remove();
        return;
      }
      render(items);
      writeStoryCache(me, items);
    })
    .catch(() => {
      if (!shown) {
        storiesDropped.add(list);
        tray.remove();
      }
    });
}

// This tab's last tray (sessionStorage), shown instantly on the next page
// load while fresh data is fetched; per user, 30 minutes at most.
const STORY_CACHE_KEY = "ig-stories-studios";
const STORY_CACHE_MAX_AGE = 30 * 60 * 1000;
// the studio lists are re-read after this long
const STUDIOS_TTL = 10 * 60 * 1000;

function readStoryCache(me) {
  try {
    const cached = JSON.parse(sessionStorage.getItem(STORY_CACHE_KEY));
    if (
      cached?.user === me &&
      Array.isArray(cached.items) &&
      Date.now() - cached.at < STORY_CACHE_MAX_AGE
    ) {
      return cached;
    }
  } catch {
    // no storage, or a broken entry
  }
  return null;
}

function writeStoryCache(me, items) {
  try {
    sessionStorage.setItem(
      STORY_CACHE_KEY,
      JSON.stringify({ at: Date.now(), user: me, items })
    );
  } catch {
    // storage full or blocked: the tray just loads normally next time
  }
}

function storySkeleton() {
  return Array.from({ length: 8 }, () => {
    const node = document.createElement("span");
    node.className = "ig-story is-skeleton";
    node.setAttribute("aria-hidden", "true");
    node.innerHTML =
      '<span class="ig-story__ring"><span class="ig-story__avatar"></span></span><span class="ig-story__label"></span>';
    return node;
  });
}

async function loadStudioStories(site) {
  const parents = await suggestedParents(site);
  const lists = await Promise.all(
    parents.map(async (parent) => {
      try {
        // include_topics: each studio's latest topics, whatever the site's
        // category page style
        const result = await ajax("/categories.json", {
          data: { parent_category_id: parent.id, include_topics: true },
        });
        return (result?.category_list?.categories || [])
          .filter((c) => c.parent_category_id === parent.id)
          .map((category) => ({ category, parent }));
      } catch {
        return [];
      }
    })
  );

  const studios = lists.flat().map(({ category: c, parent }) => {
    const times = (c.topics || [])
      .map((topic) =>
        Date.parse(topic.bumped_at || topic.last_posted_at || topic.created_at)
      )
      .filter((time) => !isNaN(time));
    const updated = times.length ? Math.max(...times) : 0;
    return {
      href: categoryUrl(c, parent),
      label: c.name || "",
      imageUrl: c.uploaded_logo?.url || c.uploaded_logo_dark?.url || null,
      color: c.color || "8e8e8e",
      updated,
      topics: c.topic_count || 0,
      // seen until the studio has something newer
      postId: `c${c.id}-${updated}`,
    };
  });

  const updated = studios
    .filter((s) => s.updated)
    .sort((a, b) => b.updated - a.updated);
  const quiet = studios
    .filter((s) => !s.updated)
    .sort((a, b) => b.topics - a.topics);
  const count = Math.min(STORY_MAX, Math.max(STORY_MIN, updated.length));
  return [...updated, ...quiet].slice(0, count);
}

// ---- people active most recently (the right column's suggestions) ----
// Newest activity first, one entry per person (not you, not system
// accounts):
//  1. everyone taking part in the page's topics (or /latest.json);
//  2. authors of Discourse's latest public posts;
//  3. topped up from the user directory (most days visited this week, then
//     this month) until PEOPLE_MAX.
const PEOPLE_MAX = 20;
// "yearly" / "all" are the directory's most expensive queries: stop before
const DIRECTORY_PERIODS = ["weekly", "monthly"];

function peopleCollector(me) {
  const people = new Map();
  // `when` is the activity time; directory people have none (0) and keep
  // the directory's order after everyone with a known time
  const consider = (username, userId, when, avatarTemplate) => {
    if (!username || username === me || !(userId > 0) || !avatarTemplate) {
      return;
    }
    const prev = people.get(username);
    if (prev && prev.when >= when) {
      return;
    }
    people.set(username, {
      username,
      when,
      imageUrl: avatarTemplate.replace("{size}", "96"),
    });
  };
  // stable sort: people with the same time keep their directory order
  const items = () =>
    [...people.values()].sort((x, y) => y.when - x.when).slice(0, PEOPLE_MAX);
  return { people, consider, items };
}

function addPosts(collector, posts) {
  for (const post of posts?.latest_posts || []) {
    if (post.post_type && post.post_type !== 1) {
      continue;
    }
    collector.consider(
      post.username,
      post.user_id,
      Date.parse(post.created_at) || 1,
      post.avatar_template
    );
  }
}

// topics from /latest.json (posters carry user_id) or from the list already
// on the page (posters carry the user itself)
function addTopics(collector, topics, usersById) {
  for (const topic of topics || []) {
    const bumped = Date.parse(topic.bumped_at || topic.last_posted_at) || 1;
    const created = Date.parse(topic.created_at) || 1;
    for (const poster of topic.posters || []) {
      const user = poster.user || usersById?.get(poster.user_id);
      if (!user) {
        continue;
      }
      const isLast =
        /latest/.test(poster.extras || "") ||
        user.username === topic.last_poster_username;
      // the last poster at the topic's last activity; the others (original
      // poster, frequent repliers) at least since it was created
      collector.consider(
        user.username,
        user.id,
        isLast ? bumped : created,
        user.avatar_template
      );
    }
  }
}

async function loadPeople(api, me) {
  const collector = peopleCollector(me);

  // the page's own topic list, already in memory: no second request
  const pageList = api.container.lookup("service:session")?.topicList;
  const pageTopics = pageList?.topics?.length ? pageList.topics : null;
  if (pageTopics) {
    addTopics(collector, pageTopics);
  }

  // the latest posts (a large payload: every post's HTML) only when the
  // page's topics don't already give enough people
  const needPosts = collector.people.size < PEOPLE_MAX;
  const [posts, latest] = await Promise.all([
    needPosts ? ajax("/posts.json").catch(() => null) : null,
    pageTopics ? null : loadLatest(),
  ]);
  addPosts(collector, posts);
  if (latest) {
    addTopics(
      collector,
      latest.topic_list?.topics,
      new Map((latest.users || []).map((u) => [u.id, u]))
    );
  }

  for (const period of DIRECTORY_PERIODS) {
    if (collector.people.size >= PEOPLE_MAX) {
      break;
    }
    let result = null;
    try {
      result = await ajax("/directory_items.json", {
        data: { period, order: "days_visited" },
      });
    } catch {
      break; // directory disabled or hidden from this visitor
    }
    for (const item of result?.directory_items || []) {
      const user = item.user;
      if (user && !collector.people.has(user.username)) {
        collector.consider(user.username, user.id, 0, user.avatar_template);
      }
    }
  }
  return collector.items();
}

function readSeen() {
  try {
    return new Set(JSON.parse(localStorage.getItem(SEEN_KEY) || "[]"));
  } catch {
    return new Set();
  }
}

function markSeen(postId) {
  try {
    const seen = [...readSeen()].filter((id) => id !== postId);
    seen.push(postId);
    localStorage.setItem(SEEN_KEY, JSON.stringify(seen.slice(-300)));
  } catch {
    // storage unavailable: the ring just stays coloured
  }
}

function storyNav(direction, sign, track) {
  const btn = document.createElement("button");
  btn.type = "button";
  btn.className = `ig-stories__nav ig-stories__nav--${direction}`;
  btn.setAttribute("aria-label", t(`stories.${direction}`));
  btn.addEventListener("click", () => {
    track.scrollBy({ left: sign * track.clientWidth * 0.8 });
  });
  return btn;
}

function storyNode({ href, label, imageUrl, color, postId, seen }, index = 0) {
  const a = document.createElement("a");
  a.className = `ig-story ig-story--studio${seen ? " is-seen" : ""}`;
  a.href = href;
  a.addEventListener("click", () => {
    markSeen(postId);
    a.classList.add("is-seen");
  });

  const ring = document.createElement("span");
  ring.className = "ig-story__ring";

  const av = document.createElement("span");
  av.className = "ig-story__avatar";
  if (imageUrl) {
    const img = document.createElement("img");
    // the rings on screen first; the rest when scrolled to
    img.loading = index < 8 ? "eager" : "lazy";
    img.decoding = "async";
    if (index < 6) {
      img.fetchPriority = "high";
    }
    img.width = img.height = 144;
    img.src = imageUrl;
    img.alt = "";
    av.append(img);
  } else {
    // no logo: the studio's first letter on its colour
    av.classList.add("is-letter");
    av.style.backgroundColor = `#${String(color || "8e8e8e").replace(/[^0-9a-f]/gi, "")}`;
    av.textContent = (label || "·").trim().charAt(0);
  }

  const text = document.createElement("span");
  text.className = "ig-story__label";
  text.textContent = label;

  ring.append(av);
  a.append(ring, text);
  return a;
}

// UI text lives in locales/ (AGENTS.md)
function t(key, options) {
  return i18n(themePrefix(`ig.${key}`), options);
}

function railLabel(key) {
  return t(`rail.${key}`);
}

// ---- Instagram right column: current user + suggestions + footer ----

// /u/<username>/messages and its inboxes: Instagram's inbox has no right
// column
function isMessagesPath() {
  return /^\/u\/[^/]+\/messages(\/|$)/.test(window.location.pathname);
}

function ensureRightSidebar(api, siteSettings) {
  // Inject as a sibling of #main-outlet inside #main-outlet-wrapper so it
  // becomes a real grid column (see right-sidebar.scss), not an overlay.
  const wrap = document.querySelector("#main-outlet-wrapper");
  if (!wrap || !isDiscovery()) {
    document.querySelector(".ig-right")?.remove();
    return;
  }
  if (wrap.querySelector(".ig-right")) {
    return;
  }

  const user = api.getCurrentUser();
  const site = api.container.lookup("service:site");
  const title = siteSettings?.title || "Moaclab";
  const aside = document.createElement("aside");
  aside.className = "ig-right";

  // 1. you — or, logged out, the sign-up / log-in module
  // logged out there is no "you" row: log in / sign up live in the rail's
  // More menu (and every rail item that needs an account leads to /login)
  if (user) {
    aside.append(meBlock(user));
  }

  // 2. suggested people
  const sugg = document.createElement("section");
  sugg.className = "ig-right__sugg";
  sugg.innerHTML = `
    <div class="ig-right__head">
      <h2>${escapeHtml(t("right.suggested"))}</h2>
      <button type="button" class="ig-right__refresh" hidden title="${escapeHtml(
        t("right.refresh")
      )}" aria-label="${escapeHtml(t("right.refresh"))}"></button>
    </div>
    <div class="ig-right__list"></div>`;
  aside.append(sugg);

  // 3. tools from the sidebar's 服务 section (Typing, 图纸, 团购 …)
  const tools = toolsBlock();
  if (tools) {
    aside.append(tools);
  }

  // 4. footer: site pages, then all categories, tags and the Q&A category
  const links = [
    ["/about", t("right.about")],
    ["/faq", t("right.faq")],
    settings.desktop_download_page ? ["/download", t("right.download")] : null,
    ["/badges", t("right.badges")],
    ["/u", t("right.users")],
    ["/categories", t("right.categories")],
    ["/tags", t("right.tags")],
    qaLink(site),
  ]
    .filter(Boolean)
    .map(([href, label]) => `<a href="${href}">${escapeHtml(label)}</a>`)
    .join('<span aria-hidden="true"> · </span>');

  const footer = document.createElement("footer");
  footer.className = "ig-right__footer";
  footer.innerHTML = `
    <nav class="ig-right__links">${links}</nav>
    <p class="ig-right__copy">© ${new Date().getFullYear()} ${escapeHtml(
      title
    )}</p>`;
  aside.append(footer);

  wrap.append(aside);

  fillPeople(
    sugg.querySelector(".ig-right__list"),
    api,
    sugg.querySelector(".ig-right__refresh")
  );
}

// the 问答与求助 category (instagram_qa_category, default 4 = /c/faq/4):
// its own name and URL when loaded, else the plain /c/<id> link
function qaLink(site) {
  const id = parseInt(settings.instagram_qa_category, 10) || 0;
  if (!id) {
    return null;
  }
  const category = findCategory(site, id);
  return [category?.url || `/c/${id}`, category?.name?.trim() || t("right.qa")];
}

function meBlock(user) {
  const me = document.createElement("div");
  me.className = "ig-right__me";
  me.innerHTML = `
    <a class="ig-right__avatar" href="/u/${user.username}/summary">
      <img src="${user.avatar_template.replace("{size}", "96")}" alt="">
    </a>
    <div class="ig-right__text">
      <a class="ig-right__user" href="/u/${user.username}/summary">${escapeHtml(
        user.username
      )}</a>
      <span class="ig-right__sub">${escapeHtml(user.name || "")}</span>
    </div>
    <a class="ig-right__action" href="/u/${user.username}/summary">${escapeHtml(
      t("right.profile")
    )}</a>`;
  return me;
}

// The sidebar's 服务 custom section (name in instagram_tools_section), read
// live so labels, links and icons stay whatever the sidebar says.
function toolsBlock() {
  const { name, links } = toolLinks();
  if (!links.length) {
    return null;
  }

  const block = document.createElement("section");
  block.className = "ig-right__tools";
  const head = document.createElement("div");
  head.className = "ig-right__head";
  const h2 = document.createElement("h2");
  h2.textContent = name || t("right.tools");
  head.append(h2);
  block.append(head);

  for (const item of links) {
    const row = document.createElement("a");
    row.className = "ig-right__row ig-right__tool";
    row.href = item.href;

    const icon = document.createElement("span");
    icon.className = "ig-right__tool-icon";
    if (item.nativeIcon) {
      icon.append(item.nativeIcon.cloneNode(true));
    }

    const label = document.createElement("span");
    label.className = "ig-right__user";
    label.textContent = item.label;

    const open = document.createElement("span");
    open.className = "ig-right__action";
    open.textContent = t("right.open");

    const text = document.createElement("span");
    text.className = "ig-right__text";
    text.append(label);

    row.append(icon, text, open);
    block.append(row);
  }
  return block;
}

// The studios: subcategories of the keyboard / keycap categories (the home
// page's stories tray). Parents are the category IDs in
// instagram_suggested_categories (default 13 = /c/keyboards/13). With the
// setting empty, top-level categories are matched by slug or name instead.
// A configured ID is resolved even when the browser has not loaded that
// category yet (sites with lazily loaded categories).
const DEFAULT_PARENT_KEYS = ["keyboards", "keycaps", "键盘", "键帽库", "键帽"];
let parentsPromise = null;

function suggestedParents(site) {
  parentsPromise ||= resolveParents(site).catch(() => []);
  return parentsPromise;
}

async function resolveParents(site) {
  const categories = site?.categories || [];
  const ids = String(settings.instagram_suggested_categories || "")
    .split("|")
    .map((v) => parseInt(v, 10))
    .filter((id) => id > 0);

  if (!ids.length) {
    return categories.filter(
      (c) =>
        !c.parent_category_id &&
        (DEFAULT_PARENT_KEYS.includes(c.slug?.toLowerCase()) ||
          DEFAULT_PARENT_KEYS.includes(c.name?.trim()))
    );
  }

  const parents = await Promise.all(
    ids.map(async (id) => {
      const known =
        categories.find((c) => c.id === id) || Category.findById?.(id);
      // all visible categories are loaded unless the site loads them lazily
      if (known || !site?.lazy_load_categories) {
        return known || null;
      }
      try {
        const result = await ajax(`/c/${id}/show.json`);
        return result?.category || null;
      } catch {
        return null;
      }
    })
  );
  return parents.filter(Boolean);
}

function categoryUrl(category, parent) {
  if (!category.slug) {
    return `/c/${category.id}`;
  }
  return parent?.slug
    ? `/c/${parent.slug}/${category.slug}/${category.id}`
    : `/c/${category.slug}/${category.id}`;
}

function shuffled(list) {
  const out = [...list];
  for (let i = out.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [out[i], out[j]] = [out[j], out[i]];
  }
  return out;
}

// "Suggested for you": people active most recently (loadPeople), five at a
// time; "换一批" shows others from the same list. Kept for FEED_TTL: the
// right column is rebuilt on every return to a feed page.
const PEOPLE_SHOWN = 5;
let peopleCache = null;

async function fillPeople(listEl, api, refreshBtn) {
  const me = api.getCurrentUser()?.username || null;
  if (
    !peopleCache ||
    peopleCache.user !== me ||
    Date.now() - peopleCache.at > FEED_TTL
  ) {
    peopleCache = {
      user: me,
      at: Date.now(),
      promise: loadPeople(api, me).catch(() => []),
    };
  }
  const people = await peopleCache.promise;

  if (!listEl.isConnected) {
    return;
  }
  if (!people.length) {
    listEl.closest(".ig-right__sugg")?.remove();
    return;
  }

  let shown = people.slice(0, PEOPLE_SHOWN);
  const render = () => {
    listEl.innerHTML = shown.map(personRow).join("");
  };
  render();

  // "换一批": a random handful, preferring people not on screen
  if (refreshBtn && people.length > PEOPLE_SHOWN) {
    refreshBtn.hidden = false;
    refreshBtn.addEventListener("click", () => {
      const current = new Set(shown.map((p) => p.username));
      shown = [
        ...shuffled(people.filter((p) => !current.has(p.username))),
        ...shuffled(people.filter((p) => current.has(p.username))),
      ].slice(0, PEOPLE_SHOWN);
      render();
    });
  }
}

function personRow(person) {
  const url = `/u/${encodeURIComponent(person.username)}`;
  const sub = t(
    person.when ? "right.recently_posted" : "right.fallback_subtitle"
  );
  return `
      <div class="ig-right__row">
        <a class="ig-right__avatar" href="${url}">
          <img src="${escapeHtml(person.imageUrl)}" alt="" loading="lazy">
        </a>
        <div class="ig-right__text">
          <a class="ig-right__user" href="${url}">${escapeHtml(person.username)}</a>
          <span class="ig-right__sub">${escapeHtml(sub)}</span>
        </div>
        <a class="ig-right__action" href="${url}">${escapeHtml(t("right.view"))}</a>
      </div>`;
}

function escapeHtml(str) {
  return String(str).replace(
    /[&<>"']/g,
    (c) =>
      ({
        "&": "&amp;",
        "<": "&lt;",
        ">": "&gt;",
        '"': "&quot;",
        "'": "&#39;",
      })[c]
  );
}
