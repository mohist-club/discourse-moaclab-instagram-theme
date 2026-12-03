// /download: the desktop client's download page (components/ig-download-page.gjs).
// A hard load of /download needs the server route from the
// discourse-moaclab-tools plugin; in-app navigation works without it.
export default function () {
  this.route("ig-download", { path: "/download" });
}
