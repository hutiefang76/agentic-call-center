<template>
  <main class="auth-page">
    <div class="auth-card">
      <div class="auth-brand">
        <img src="/brand-mark.svg" width="44" height="44" alt="" />
        <span>Agentic 呼叫中心</span>
      </div>
      <h1>{{ title }}</h1>
      <slot />
    </div>
  </main>
</template>

<script setup>
defineProps({
  title: { type: String, required: true }
})
</script>

<style scoped>
.auth-page {
  flex: 1;
  display: grid;
  place-items: center;
  padding: 64px 20px 32px;
  background:
    radial-gradient(ellipse at 24% 8%, var(--brand-wash), transparent 58%),
    var(--el-bg-color-page);
}
.auth-card {
  width: min(100%, 390px);
  padding: 30px;
  border: 1px solid var(--el-border-color-light);
  border-radius: 18px;
  background: var(--el-bg-color);
  box-shadow: 0 14px 40px var(--brand-shadow);
}
.auth-brand {
  display: flex;
  align-items: center;
  gap: 12px;
  font-size: 17px;
  font-weight: 700;
}
h1 {
  margin: 24px 0 18px;
  font-size: 22px;
  line-height: 1.4;
}
</style>
