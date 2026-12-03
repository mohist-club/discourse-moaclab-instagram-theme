import DiscourseRoute from "discourse/routes/discourse";
import { i18n } from "discourse-i18n";

export default class IgDownloadRoute extends DiscourseRoute {
  titleToken() {
    return i18n(themePrefix("ig.download.title"));
  }
}
