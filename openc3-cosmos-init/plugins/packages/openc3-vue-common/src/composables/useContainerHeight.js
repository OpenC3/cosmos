// @ts-check
import { computed } from 'vue'

/**
 * The height for a tool that fills the page. With more than one tool on the
 * page it's the height of the tool's pane, which ToolPane.vue sets as
 * --openc3-tool-height. Tools can use that in their own CSS, with a fallback
 * for when they have the page to themselves.
 */
export function useContainerHeight() {
  const containerHeight = computed(() => {
    // if openc3-tool-base/src/App.vue <v-main /> style is changed from using min-height to height, this may become unnecessary
    const header = document.getElementById('openc3-app-toolbar')
    const footer = document.getElementById('footer')
    const main = document.getElementsByTagName('main')[0]
    const mainDiv = main.children[0]
    const mainDivStyles = getComputedStyle(mainDiv)
    const headerHeight = header
      ? header.offsetHeight +
        Number.parseFloat(getComputedStyle(header).marginTop)
      : 0
    const footerHeight = footer
      ? footer.offsetHeight +
        Number.parseFloat(getComputedStyle(footer).marginBottom)
      : 0
    const around =
      headerHeight +
      footerHeight +
      Number.parseInt(mainDivStyles.paddingTop) +
      Number.parseInt(mainDivStyles.paddingBottom)
    return `var(--openc3-tool-height, calc(100vh - ${around}px))`
  })

  return containerHeight
}
