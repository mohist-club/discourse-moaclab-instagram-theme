import DModal from "discourse/components/d-modal";
import IgExploreSearch from "./ig-explore-search";

// The desktop client's search dialog (sidebar "搜索", ⌘K / Ctrl+K): the
// Explore search field and live results, centred over the page.
const IgSearchModal = <template>
  <DModal
    @closeModal={{@closeModal}}
    @hideHeader={{true}}
    class="ig-search-modal"
  >
    <:body>
      <IgExploreSearch @inModal={{true}} @onClose={{@closeModal}} />
    </:body>
  </DModal>
</template>;

export default IgSearchModal;
