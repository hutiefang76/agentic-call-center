/**
 * 主题（浅色 / 深色）状态：
 * - 通过 <html class="dark"> 驱动 Element Plus 的深色变量
 * - 通过 color-scheme 让原生滚动条、输入控件跟随主题
 * - localStorage 持久化用户选择；未选择时跟随系统
 */
import { computed, ref } from 'vue'

const STORAGE_KEY = 'agentic-call-center:theme'
const root = document.documentElement
const systemQuery = window.matchMedia?.('(prefers-color-scheme: dark)')

/** 已保存的选择优先，否则跟随系统外观 */
function initialTheme() {
  const saved = localStorage.getItem(STORAGE_KEY)
  if (saved === 'light' || saved === 'dark') return saved
  return systemQuery?.matches ? 'dark' : 'light'
}

const theme = ref(initialTheme())
const isDark = computed(() => theme.value === 'dark')

/** 把主题落到 <html> 上（同步执行，避免切换时闪烁） */
function applyTheme(value) {
  const dark = value === 'dark'
  root.classList.toggle('dark', dark)
  root.style.colorScheme = value
  root.dataset.theme = value
}

applyTheme(theme.value)

/** 设置主题并持久化 */
export function setTheme(value) {
  theme.value = value === 'dark' ? 'dark' : 'light'
  applyTheme(theme.value)
  localStorage.setItem(STORAGE_KEY, theme.value)
}

/** 在浅色 / 深色之间切换 */
export function toggleTheme() {
  setTheme(theme.value === 'dark' ? 'light' : 'dark')
}

// 用户尚未手动选择时，跟随系统外观变化
systemQuery?.addEventListener?.('change', (e) => {
  if (!localStorage.getItem(STORAGE_KEY)) {
    theme.value = e.matches ? 'dark' : 'light'
    applyTheme(theme.value)
  }
})

export { theme, isDark }
