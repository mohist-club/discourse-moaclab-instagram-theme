# frozen_string_literal: true

# Measurement specs (performance, web vitals / SEO, Lighthouse) and the
# other system specs together need more than the CI's 10 minutes, so the
# measurements run in their own workflow (.github/workflows/
# theme-measurements.yml: weekly, or started by hand) and pushes run the rest
MEASUREMENT_RUN = %w[schedule workflow_dispatch].include?(ENV["GITHUB_EVENT_NAME"]) unless defined?(
  MEASUREMENT_RUN
)

RSpec.describe "Instagram theme", unless: MEASUREMENT_RUN do
  let!(:theme) { upload_theme }

  fab!(:user) { Fabricate(:user, trust_level: TrustLevel[1]) }
  fab!(:category)
  fab!(:topics) do
    Fabricate.times(3, :topic, category: category).each { |topic| Fabricate(:post, topic: topic) }
  end

  before { sign_in(user) }

  def update_setting(name, value)
    theme.update_setting(name, value)
    theme.save!
  end

  describe "feed" do
    it "renders each topic as an Instagram post card" do
      visit("/latest")

      expect(page).to have_css(".topic-list-item .ig-post", count: topics.size)
      topics.each { |topic| expect(page).to have_css(".ig-post", text: topic.title) }
      expect(page).to have_css(".ig-post .ig-post__like")
    end

    it "keeps Discourse's own topic rows when card_feed is off" do
      update_setting(:card_feed, false)

      visit("/latest")

      expect(page).to have_css(".topic-list-item .main-link", count: topics.size)
      expect(page).to have_no_css(".ig-post")
    end
  end

  describe "desktop shell" do
    it "adds the left rail and the shell class" do
      visit("/latest")

      expect(page).to have_css("#ig-rail")
      expect(page).to have_css("body.ig-desktop-shell")
    end

    it "keeps the light rail logo in light mode, with the dark one ready" do
      light = Fabricate(:upload)
      dark = Fabricate(:upload)
      SiteSetting.logo_small = light
      SiteSetting.logo_small_dark = dark

      visit("/latest")

      logo = find("#ig-rail .ig-logo-glyph img")
      expect(logo[:src]).to end_with(light.url)
      expect(logo["data-ig-dark"]).to end_with(dark.url)
    end

    it "leaves the native sidebar when instagram_desktop_shell is off" do
      update_setting(:instagram_desktop_shell, false)

      visit("/latest")

      expect(page).to have_css(".sidebar-wrapper")
      expect(page).to have_no_css("#ig-rail")
      expect(page).to have_no_css("body.ig-desktop-shell")
    end
  end

  describe "studios page" do
    fab!(:parent) { Fabricate(:category, name: "Keyboards") }
    fab!(:studios) { Fabricate.times(4, :category, parent_category: parent) }

    let(:studios_path) { "#{parent.url}/subcategories" }

    before { update_setting(:instagram_suggested_categories, parent.id.to_s) }

    it "puts 工作室 in the rail in place of Search" do
      visit("/latest")

      expect(page).to have_css(
        "#ig-rail a.ig-rail-link[data-key='studios'][href='#{studios_path}']",
      )
      expect(page).to have_no_css("#ig-rail a.ig-rail-link[data-key='search']")
    end

    it "lists 全部 and the studios beside the latest topics, and swaps them in place" do
      topic = Fabricate(:topic, category: studios.first, title: "A studio's first post here")
      Fabricate(:post, topic: topic)
      # topic counts and featured topics are kept by background jobs
      Category.update_stats
      CategoryFeaturedTopic.feature_topics

      visit(studios_path)

      expect(page).to have_css("body.ig-studios-page")
      expect(page).to have_css(".ig-st-row--all.is-active")
      expect(page).to have_css(".ig-st-row--following")
      # every studio, the one with a post first
      expect(page).to have_css(".ig-st-row[data-studio]", count: studios.size)
      expect(find(".ig-st-row[data-studio]", match: :first)).to have_text(studios.first.name)
      # 全部: no header, tabs and the parent's latest topics
      expect(page).to have_no_css(".ig-studio--embedded")
      expect(page).to have_css(".ig-st-tab.is-active[data-tab='latest']")
      expect(page).to have_css(".ig-st-tile[data-topic-id='#{topic.id}']")
      expect(page).to have_css("#ig-rail a.ig-rail-link.active[data-key='studios']")

      find(".ig-st-row[data-studio]", match: :first).click

      # the studio's own page header, in place, with its icon tabs
      expect(page).to have_css(".ig-studio--embedded .ig-studio__name", text: studios.first.name)
      expect(page).to have_css(".ig-studio--embedded .ig-studio__tab--posts.is-active")
      expect(page).to have_no_css("body.ig-studio-page")
      expect(page).to have_css(".ig-st-tile[data-topic-id='#{topic.id}']")
      expect(page).to have_current_path(/[?&]studio=/)

      find(".ig-studio--embedded .ig-studio__tab--about").click

      expect(page).to have_css(".ig-studio--embedded .ig-studio__about")
      expect(page).to have_no_css(".ig-st-grid")
      expect(page).to have_current_path(/[?&]studio=/)

      find(".ig-studio--embedded .ig-studio__tab--posts").click

      expect(page).to have_css(".ig-st-tile[data-topic-id='#{topic.id}']")
      expect(page).to have_current_path(/[?&]studio=/)

      find(".ig-st-row--following").click

      expect(page).to have_css(".ig-st__heading")
      expect(page).to have_css("#ig-rail a.ig-rail-link.active[data-key='following']")
      expect(page).to have_no_css("#ig-rail a.ig-rail-link.active[data-key='studios']")

      # the rail's 我的关注 from another page lands on the same pick
      visit("/latest")
      find("#ig-rail a.ig-rail-link[data-key='following']").click

      expect(page).to have_css(".ig-st-row--following.is-active")
      expect(page).to have_current_path(/[?&]studio=following/)

      find("#ig-rail a.ig-rail-link[data-key='studios']").click

      expect(page).to have_css(".ig-st-row--all.is-active")
    end

    it "leaves /categories as Discourse's own page" do
      visit("/categories")

      expect(page).to have_css(".category-list, .category-boxes, .categories-list")
      expect(page).to have_no_css(".ig-st")
      expect(page).to have_no_css("body.ig-studios-page")
    end

    it "keeps Search and the native page when instagram_studios_page is off" do
      update_setting(:instagram_studios_page, false)

      visit(studios_path)

      expect(page).to have_css("#ig-rail a.ig-rail-link[data-key='search']")
      expect(page).to have_no_css("#ig-rail a.ig-rail-link[data-key='studios']")
      expect(page).to have_no_css(".ig-st")
    end
  end

  describe "studio page" do
    fab!(:parent) { Fabricate(:category, name: "Keyboards") }
    fab!(:studio) { Fabricate(:category, name: "Newone", parent_category: parent) }
    fab!(:works_tag) { Fabricate(:tag, name: "作品") }
    fab!(:studio_topic) do
      Fabricate(:topic, category: studio).tap { |topic| Fabricate(:post, topic: topic) }
    end

    before do
      update_setting(:instagram_suggested_categories, parent.id.to_s)
      update_setting(:instagram_explore_category, parent.id)
      update_setting(
        :instagram_studio_links,
        [
          {
            "category" => [studio.id],
            "discord" => "https://discord.gg/moaclab-test",
            "website" => "https://www.example.com/",
          },
        ],
      )
    end

    it "shows the studio's links, icon tabs and its posts as a grid" do
      visit(studio.url)

      expect(page).to have_css("body.ig-studio-page.ig-explore")
      expect(page).to have_css(".ig-studio__link--discord[href='https://discord.gg/moaclab-test']")
      expect(page).to have_css(".ig-studio__link--website", text: "example.com")
      expect(page).to have_css(".ig-studio__tab", count: 4)
      expect(page).to have_css(".ig-studio__tab--posts.is-active")
      expect(page).to have_css(
        ".ig-studio__tab--works[href='/tags#{studio.url}/#{CGI.escape("作品")}']",
      )
      expect(page).to have_css(".topic-list .ig-post", text: studio_topic.title, visible: :all)
      # the category's about topic is the About tab, not a tile
      expect(page).to have_no_css(".topic-list-item:has(.ig-post--category-about)")
    end

    it "shows the category's about topic in the About tab" do
      visit(studio.url)

      find(".ig-studio__tab--about").click

      expect(page).to have_css(".ig-studio__tab--about.is-active")
      expect(page).to have_css("body.ig-studio-about-open")
      expect(page).to have_css(".ig-studio__about")
      expect(page).to have_no_css(".topic-list")
    end

    it "shows no links for a studio without an entry, and no Works tab without its tag" do
      update_setting(:instagram_studio_links, [])
      works_tag.destroy!

      visit(studio.url)

      expect(page).to have_css(".ig-studio__tab", count: 3)
      expect(page).to have_no_css(".ig-studio__links")
      expect(page).to have_no_css(".ig-studio__tab--works")
    end
  end

  describe "home stories tray" do
    fab!(:parent) { Fabricate(:category, name: "Keyboards") }
    fab!(:studios) { Fabricate.times(12, :category, parent_category: parent) }
    fab!(:studio_topics) do
      studios
        .first(3)
        .each_with_index
        .map do |studio, i|
          Fabricate(:topic, category: studio, bumped_at: (i + 1).days.ago).tap do |topic|
            Fabricate(:post, topic: topic)
          end
        end
    end

    before do
      update_setting(:instagram_suggested_categories, parent.id.to_s)
      # topic counts and featured topics are kept by background jobs
      Category.update_stats
      CategoryFeaturedTopic.feature_topics
    end

    it "shows the studios updated most recently, topped up to seven, each opening its page" do
      visit("/")

      expect(page).to have_css(".ig-stories a.ig-story--studio", count: 7)
      first_ring = find(".ig-stories a.ig-story--studio", match: :first)
      expect(first_ring[:href]).to end_with(studios.first.url)
      studios
        .first(3)
        .each { |studio| expect(page).to have_css(".ig-stories a.ig-story[href$='#{studio.url}']") }
    end
  end

  describe "home stories tray without studios" do
    fab!(:parent) { Fabricate(:category, name: "Keyboards") }

    before { update_setting(:instagram_suggested_categories, parent.id.to_s) }

    it "leaves the tray out and asks for the studios once" do
      visit("/")

      expect(page).to have_css(".topic-list-item .ig-post", count: topics.size)
      expect(page).to have_no_css(".ig-stories")
      # a dropped tray used to be built again at once, fetching again forever
      sleep 1
      requests = page.evaluate_script(<<~JS)
          performance
            .getEntriesByType("resource")
            .filter((entry) => entry.name.includes("/categories.json"))
            .length
        JS
      expect(requests).to eq(1)
      expect(page).to have_no_css(".ig-stories")
    end
  end

  describe "right column" do
    it "suggests people, each linking to their profile" do
      visit("/latest")

      expect(page).to have_css(".ig-right__sugg a.ig-right__user[href^='/u/']")
      expect(page).to have_no_css(".ig-right__sugg .ig-right__follow")
    end

    it "is left out of the private messages inbox" do
      visit("/latest")
      expect(page).to have_css(".ig-right__sugg")

      visit("/u/#{user.username}/messages")

      expect(page).to have_css("body.user-messages-page")
      expect(page).to have_no_css(".ig-right")
      expect(page).to have_no_css("body.ig-rightcol")
    end

    it "links to the desktop client's download page" do
      visit("/latest")

      find(".ig-right__links a[href='/download']").click

      expect(page).to have_current_path("/download")
      expect(page).to have_css("body.ig-download-page .ig-download__hero")
      expect(page).to have_css(".ig-download__actions .ig-download__btn", count: 2)
      expect(page).to have_css(".ig-download__feature", count: 6)
    end
  end

  describe "desktop client mode" do
    # what the Moaclab desktop client injects before the page's own scripts
    def open_in_desktop_client(path, platform: "windows", update: nil, check: nil)
      script = <<~JS
          // init scripts can run before <html> exists
          new MutationObserver((_, observer) => {
            if (document.documentElement) {
              document.documentElement.classList.add("moaclab-desktop");
              observer.disconnect();
            }
          }).observe(document, { childList: true });
          window.moaclabDesktop = {
            platform: "#{platform}", version: "0.0.0",
            command() {}, minimize() {}, toggleMaximize() {}, toggleFullscreen() {}, close() {},
            notify() {}, setBadge() {}, openExternal() {},
            update: #{update ? "\"#{update}\"" : "null"},
            installUpdate() { window.__moaclabInstalled = true; return Promise.resolve(); },
            #{check ? "checkUpdate() { return Promise.resolve(\"#{check}\"); }," : ""}
          };
        JS
      page.driver.with_playwright_page { |pw| pw.add_init_script(script: script) }
      visit(path)
    end

    it "is off in a browser" do
      visit("/latest")

      expect(page).to have_css("#ig-rail")
      expect(page).to have_no_css("body.ig-desktop-app")
      expect(page).to have_no_css(".ig-app-toolbar")
    end

    it "turns the rail into the client sidebar with a toolbar" do
      open_in_desktop_client("/latest")

      expect(page).to have_css("body.ig-desktop-app.ig-desktop-app--windows")
      expect(page).to have_css(".ig-app-toolbar .ig-app-btn--reload")
      expect(page).to have_css(".ig-app-toolbar .ig-app-wincontrols .ig-app-wc", count: 3)
      expect(page).to have_css("#ig-rail .ig-app-sections .ig-rail-link--sub", minimum: 1)
      expect(page).to have_no_css(".d-header", visible: :visible)
      expect(page).to have_no_css(".ig-right")
    end

    it "puts the sidebar toggle at the sidebar's top, its own nav and an account row" do
      open_in_desktop_client("/latest", platform: "macos")

      expect(page).to have_css(".ig-app-sidehead .ig-app-sidehead__bar .ig-app-btn", count: 1)
      expect(page).to have_css(".ig-app-toolbar .ig-app-toolbar__nav .ig-app-btn--back")
      expect(page).to have_css(".ig-app-toolbar .ig-app-toolbar__nav .ig-app-btn--forward")
      # 首页, 搜索, 消息 (我的关注 needs the studios page); 新话题 is in the tab bar
      expect(page).to have_css("#ig-rail .ig-rail-nav > .ig-rail-link", count: 3)
      expect(page).to have_css("#ig-rail .ig-rail-nav .ig-app-action", count: 1)
      expect(page).to have_no_css("#ig-rail [data-key='app-new']")
      expect(page).to have_no_css("#ig-rail .ig-rail-nav [data-key='explore']")
      expect(page).to have_no_css("#ig-rail .ig-rail-nav [data-key='activity']")
      expect(page).to have_css(".ig-app-toolbar .ig-app-create", visible: :visible)
      expect(page).to have_css("#ig-rail .ig-rail-foot .ig-app-account", visible: :visible)
      expect(page).to have_no_css("#ig-rail .ig-rail-menu-btn[data-key='more']")
      expect(page).to have_no_css("#ig-rail .ig-rail-menu-btn[data-key='apps']")

      find(".ig-app-btn--sidebar").click

      expect(page).to have_css("body.ig-app-sidebar-collapsed")
      expect(page).to have_no_css(".sidebar-wrapper", visible: :visible)
      expect(page).to have_css(".ig-app-toolbar .ig-app-create", visible: :visible)
      expect(page).to have_css(".ig-app-toolbar .ig-app-btn--search", visible: :visible)
    end

    it "opens topics in tabs and brings the main tab back for list pages" do
      open_in_desktop_client("/latest", platform: "macos")

      expect(page).to have_css(".ig-app-tabs .ig-app-tab", count: 1)
      visit_topic = topics.first
      find(
        ".topic-list-item a[href*='/t/#{visit_topic.slug}/#{visit_topic.id}']",
        match: :first,
      ).click

      expect(page).to have_current_path(%r{/t/#{visit_topic.slug}/#{visit_topic.id}})
      expect(page).to have_css(".ig-app-tabs .ig-app-tab", count: 2)
      expect(page).to have_css(".ig-app-tab.is-active .ig-app-tab__close", visible: :all)

      find("#ig-rail .ig-rail-link[data-key='home']").click

      expect(page).to have_css(".ig-app-tab:first-child.is-active")
      expect(page).to have_css(".ig-app-tabs .ig-app-tab", count: 2)

      # the client's shortcuts arrive as commands: ⌘2 (second tab), ⌘W
      send_client_command = ->(name) { page.execute_script(<<~JS) }
          window.dispatchEvent(new CustomEvent("moaclab-desktop:command", {
            detail: { command: #{name.to_json} }, cancelable: true,
          }));
        JS

      send_client_command.call("select-tab-2")
      expect(page).to have_css(".ig-app-tab:nth-child(2).is-active")
      expect(page).to have_current_path(%r{/t/#{visit_topic.slug}/#{visit_topic.id}})

      send_client_command.call("close-tab")
      expect(page).to have_css(".ig-app-tabs .ig-app-tab", count: 1)
      expect(page).to have_css(".ig-app-tab:first-child.is-active")
    end

    it "shows Update when the client found a new version, and notifications" do
      open_in_desktop_client("/latest", platform: "macos", update: "9.9.9")

      expect(page).to have_css(".ig-app-toolbar .ig-app-btn--bell")
      find(".ig-app-update", text: "9.9.9").click

      expect(page.evaluate_script("window.__moaclabInstalled")).to eq(true)

      find(".ig-app-btn--bell").click
      expect(page).to have_css(".ig-app-usermenu .user-menu")
    end

    it "checks for a new version from the reload button and offers it" do
      open_in_desktop_client("/latest", platform: "macos", check: "9.9.9")

      find(".ig-app-btn--reload").click

      expect(page).to have_css(".dialog-body", text: "9.9.9")
      expect(page).to have_css(".ig-app-update", text: "9.9.9")
      find(".dialog-footer .btn-primary").click

      expect(page.evaluate_script("window.__moaclabInstalled")).to eq(true)
    end

    it "draws the page scrollbar below the tab bar" do
      Fabricate.times(30, :topic)
      open_in_desktop_client("/latest", platform: "macos")

      expect(page).to have_css(".ig-app-scrollbar", visible: :all)
      top =
        page.evaluate_script(
          "document.querySelector('.ig-app-scrollbar').getBoundingClientRect().top",
        )
      expect(top).to eq(52)
      expect(
        page.evaluate_script("getComputedStyle(document.documentElement).scrollbarWidth"),
      ).to eq("none")
    end

    it "searches from the sidebar's search dialog" do
      open_in_desktop_client("/latest", platform: "macos")

      expect(page).to have_no_css(".ig-app-wincontrols")
      find("#ig-rail .ig-app-action[data-key='app-search']").click
      expect(page).to have_css(".ig-search-modal .ig-search--modal")
      find(".ig-search-modal .ig-search__input").fill_in(with: "keyboard")
      find(".ig-search-modal .ig-search__input").send_keys(:enter)

      expect(page).to have_current_path(%r{/search\?q=keyboard})
    end

    it "opens log-in as a dialog over the page" do
      Capybara.reset_session!
      open_in_desktop_client("/latest", platform: "macos")

      find("#ig-rail .ig-rail-link[data-key='login']").click

      expect(page).to have_css(".ig-auth-dialog iframe.ig-auth-dialog__frame")
      expect(page).to have_current_path("/latest")
      expect(page).to have_css(".ig-auth-dialog.is-ready")
      within_frame(find(".ig-auth-dialog__frame")) do
        expect(page).to have_css("body.ig-auth-embed")
        expect(page).to have_css("#login-account-name")
        expect(page).to have_no_css(".d-header", visible: :visible)
        expect(page).to have_no_css(".ig-bottom-nav", visible: :visible)
      end

      find(".ig-auth-dialog__close").click
      expect(page).to have_no_css(".ig-auth-dialog")
    end

    it "is skipped when desktop_app_mode is off" do
      update_setting(:desktop_app_mode, false)

      open_in_desktop_client("/latest")

      expect(page).to have_css("#ig-rail")
      expect(page).to have_no_css("body.ig-desktop-app")
      expect(page).to have_no_css(".ig-app-toolbar")
    end
  end
end
