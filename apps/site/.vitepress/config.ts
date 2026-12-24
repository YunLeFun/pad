import { defineConfig } from 'vitepress'

export default defineConfig({
  lang: 'zh-Hans',
  title: '云板',
  titleTemplate: ':title · 云板',
  description: '把 iPhone 变成 Mac 的无线触控板，支持双指滚动、无障碍焦点导航、语音输入、切换应用与会话、自定义快捷键与按需随身看屏。',
  cleanUrls: true,
  appearance: false,
  lastUpdated: true,
  head: [
    ['link', { rel: 'icon', type: 'image/svg+xml', href: '/icon.svg' }],
    ['link', { rel: 'icon', href: '/favicon.ico', sizes: '32x32' }],
    ['link', { rel: 'apple-touch-icon', sizes: '180x180', href: '/apple-touch-icon.png' }],
    ['meta', { property: 'og:type', content: 'website' }],
    ['meta', { property: 'og:site_name', content: '云板 · YunPad' }],
    ['meta', { property: 'og:title', content: '云板 · 用 iPhone 掌控 Mac' }],
    ['meta', { property: 'og:description', content: '把 iPhone 变成 Mac 的无线触控板，支持双指滚动、无障碍焦点导航、语音输入、切换应用与会话、自定义快捷键与按需随身看屏。' }],
    ['meta', { property: 'og:image', content: 'https://pad.yunle.fun/yunpad.webp' }],
    ['meta', { property: 'og:url', content: 'https://pad.yunle.fun/' }],
    ['meta', { name: 'twitter:card', content: 'summary_large_image' }],
    ['meta', { name: 'theme-color', content: '#f7f9fc' }],
  ],
  transformPageData(pageData) {
    const slug = pageData.relativePath
      .replace(/(^|\/)index\.md$/, '$1')
      .replace(/\.md$/, '')
    const canonical = slug
      ? `https://pad.yunle.fun/${slug.replace(/\/$/, '')}${pageData.relativePath.endsWith('index.md') ? '/' : ''}`
      : 'https://pad.yunle.fun/'
    pageData.frontmatter.head ??= []
    pageData.frontmatter.head.push(
      ['link', { rel: 'canonical', href: canonical }],
      ['meta', { property: 'og:url', content: canonical }],
    )
  },
  themeConfig: {
    logo: '/icon.svg',
    siteTitle: '云板',
    nav: [
      { text: '使用指南', link: '/guide/', activeMatch: '^/guide/' },
      { text: '研发手记', link: '/notes/', activeMatch: '^/notes/' },
      { text: '通信架构', link: '/architecture/', activeMatch: '^/architecture/' },
      { text: '获取体验版', link: '/download/', activeMatch: '^/download/' },
    ],
    sidebar: [
      {
        text: '使用指南',
        items: [
          { text: '快速上手与交互演示', link: '/guide/' },
          { text: '语音编程手册', link: '/guide/voice-playbook' },
        ],
      },
      {
        text: '设计与架构',
        items: [
          { text: '研发手记', link: '/notes/' },
          { text: '通信与模块架构', link: '/architecture/' },
        ],
      },
      {
        text: '获取与政策',
        items: [
          { text: '获取体验版', link: '/download/' },
          { text: '隐私政策', link: '/privacy' },
        ],
      },
    ],
    search: {
      provider: 'local',
      options: {
        translations: {
          button: {
            buttonText: '搜索文档',
            buttonAriaLabel: '搜索文档',
          },
          modal: {
            noResultsText: '没有找到相关内容',
            resetButtonTitle: '清除搜索条件',
            footer: {
              selectText: '选择',
              navigateText: '切换',
              closeText: '关闭',
            },
          },
        },
      },
    },
    outline: {
      level: [2, 3],
      label: '本页目录',
    },
    docFooter: {
      prev: '上一页',
      next: '下一页',
    },
    lastUpdated: {
      text: '最近更新',
    },
    returnToTopLabel: '回到顶部',
    sidebarMenuLabel: '目录',
    socialLinks: [
      { icon: 'github', link: 'https://github.com/YunLeFun/pad' },
    ],
    footer: {
      message: '纯本地 LAN / AWDL 直连 · 零账号 · 零云端中转',
      copyright: 'MIT License · 云乐坊 YunPad',
    },
  },
})
