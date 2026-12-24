import DefaultTheme from 'vitepress/theme'
import type { Theme } from 'vitepress'
import Layout from './Layout.vue'
import DocDemoCard from './components/DocDemoCard.vue'
import PadDownloadTable from './components/PadDownloadTable.vue'
import PairingDemo from './components/demos/PairingDemo.vue'
import TouchpadDemo from './components/demos/TouchpadDemo.vue'
import CaretDemo from './components/demos/CaretDemo.vue'
import FocusDemo from './components/demos/FocusDemo.vue'
import WritingDemo from './components/demos/WritingDemo.vue'
import LiveViewDemo from './components/demos/LiveViewDemo.vue'
import SofaDemo from './components/demos/SofaDemo.vue'
import PacketSimDemo from './components/demos/PacketSimDemo.vue'
import './styles/tokens.css'
import './styles/custom.css'

const theme: Theme = {
  extends: DefaultTheme,
  Layout,
  enhanceApp({ app }) {
    app.component('DocDemoCard', DocDemoCard)
    app.component('PadDownloadTable', PadDownloadTable)
    app.component('PairingDemo', PairingDemo)
    app.component('TouchpadDemo', TouchpadDemo)
    app.component('CaretDemo', CaretDemo)
    app.component('FocusDemo', FocusDemo)
    app.component('WritingDemo', WritingDemo)
    app.component('LiveViewDemo', LiveViewDemo)
    app.component('SofaDemo', SofaDemo)
    app.component('PacketSimDemo', PacketSimDemo)
  },
}

export default theme
