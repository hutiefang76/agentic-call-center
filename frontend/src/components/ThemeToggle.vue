<template>
  <!-- 主题切换按钮：月亮=切深色，太阳=切浅色 -->
  <el-tooltip :content="isDark ? '切换到浅色模式' : '切换到深色模式'" placement="bottom">
    <el-button
      class="theme-toggle"
      :class="{ floating }"
      circle
      :aria-label="isDark ? '切换到浅色模式' : '切换到深色模式'"
      @click="toggleTheme"
    >
      <el-icon :size="18">
        <Sunny v-if="isDark" />
        <Moon v-else />
      </el-icon>
    </el-button>
  </el-tooltip>
</template>

<script setup>
import { Moon, Sunny } from '@element-plus/icons-vue'
import { isDark, toggleTheme } from '../composables/useTheme'

defineProps({
  /** 登录/注册页没有导航栏，用悬浮按钮 */
  floating: { type: Boolean, default: false }
})
</script>

<style scoped>
.theme-toggle { font-size: 18px; }
.theme-toggle.floating {
  position: fixed;
  right: 20px;
  top: 16px;
  z-index: 2000;
  background: var(--el-bg-color);
  border: 1px solid var(--el-border-color-light);
  box-shadow: var(--el-box-shadow-light);
}
</style>
