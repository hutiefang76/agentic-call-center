<template>
  <div :id="panelId" class="trace-panel">
    <button
      type="button"
      class="trace-head"
      :aria-expanded="expanded"
      :aria-controls="`${panelId}-details`"
      @click="expanded = !expanded"
    >
      <el-icon class="chev" :class="{ open: expanded }" aria-hidden="true"><ArrowRight /></el-icon>
      <span class="title">执行轨迹</span>
      <span v-if="routeLabel">{{ routeLabel }}</span>
      <span v-if="statusLabel" class="trace-status">{{ statusLabel }}</span>
    </button>
    <el-collapse-transition>
      <div v-show="expanded" :id="`${panelId}-details`" class="trace-body">
        <dl v-if="metrics.length" class="trace-metrics">
          <div v-for="metric in metrics" :key="metric.label">
            <dt>{{ metric.label }}</dt>
            <dd>{{ metric.value }}</dd>
          </div>
        </dl>
        <dl v-if="modelCalls.length" class="model-calls">
          <div v-for="(call, index) in modelCalls" :key="index">
            <dt>{{ MODEL_ROLE_LABEL[call.role] }}</dt>
            <dd>{{ call.kind === 'mock' ? '模拟模型（Lite）' : call.model }}</dd>
          </div>
        </dl>
        <el-timeline v-if="trace.length">
          <el-timeline-item
            v-for="(t, i) in trace"
            :key="i"
            :type="itemType(t)"
            :hollow="stepFailed(t)"
          >
            <div class="step-head">
              <el-tag size="small" :type="itemType(t)" effect="plain">
                {{ nodeLabel(t) }}
              </el-tag>
              <span v-if="t.tool_name" class="tool">{{ t.tool_name }}</span>
              <span v-if="t.status === 'empty'">未命中</span>
              <span v-else-if="stepFailed(t)" class="fail">{{ t.status === 'timeout' ? '超时' : '失败' }}</span>
              <span v-if="Number.isFinite(t.latency_ms)">{{ duration(t.latency_ms) }}</span>
            </div>
            <div v-if="t.args_preview" class="line">
              <span class="k">参数</span><code>{{ t.args_preview }}</code>
            </div>
            <div v-if="t.result_preview" class="line">
              <span class="k">结果</span><code>{{ t.result_preview }}</code>
            </div>
          </el-timeline-item>
        </el-timeline>
        <p v-else-if="!metrics.length && !modelCalls.length" class="no-trace">该回答未记录执行详情。</p>
      </div>
    </el-collapse-transition>
  </div>
</template>

<script setup>
import { computed } from 'vue'
import { ArrowRight } from '@element-plus/icons-vue'

const props = defineProps({
  panelId: { type: String, required: true },
  trace: { type: Array, default: () => [] },
  meta: { type: Object, default: null }
})

const expanded = defineModel('expanded', { type: Boolean, default: false })

const NODE_LABEL = {
  route: '路由',
  retrieval: '检索',
  agent: '决策',
  tool_call: '调用工具',
  tool_result: '工具结果',
  finalize: '生成回答',
  verify: '引用校验',
  general_chat: '通用回答'
}
const ROUTE_LABEL = {
  chitchat: '闲聊',
  kb_simple: '单跳知识',
  business: '业务办理',
  multi_hop: '多跳对比'
}
const STATUS_LABEL = {
  ok: '完成',
  complete: '完成',
  partial: '部分完成',
  fallback: '回退',
  timeout: '超时',
  error: '失败'
}
const MODEL_ROLE_LABEL = {
  rewrite: '改写模型',
  planning: '规划模型',
  answer: '回答模型'
}

const numberFormat = new Intl.NumberFormat('zh-CN', { maximumFractionDigits: 2 })

const routeLabel = computed(() => ROUTE_LABEL[props.meta?.route] || props.meta?.route || '')
const statusLabel = computed(() => STATUS_LABEL[props.meta?.status] || '')
const metrics = computed(() => {
  const meta = props.meta
  const times = [
    ['总耗时', meta?.latency_ms],
    ['首字耗时', meta?.first_token_ms],
    ['检索耗时', meta?.retrieval_ms],
    ['重排耗时', meta?.rerank_ms],
    ['模型耗时', meta?.llm_ms]
  ].filter(([, value]) => Number.isFinite(value))
    .map(([label, value]) => ({ label, value: duration(value) }))
  if (Number.isFinite(meta?.token_usage)) {
    times.push({ label: '已记录 Token', value: numberFormat.format(meta.token_usage) })
  }
  return times
})
const modelCalls = computed(() => {
  const calls = props.meta?.model_calls
  if (!Array.isArray(calls)) return []
  return calls.filter((call) => MODEL_ROLE_LABEL[call?.role] && call.model)
})

function duration(ms) {
  return ms >= 1000 ? `${numberFormat.format(ms / 1000)} 秒` : `${numberFormat.format(ms)} 毫秒`
}

function stepFailed(step) {
  if (step.status) return ['error', 'failed', 'timeout'].includes(step.status)
  return step.ok === 0 || step.ok === false
}

function nodeLabel(t) {
  return NODE_LABEL[t.node] || t.node || '步骤'
}

function itemType(t) {
  if (stepFailed(t)) return 'danger'
  if (t.node === 'tool_call' || t.node === 'tool_result') return 'primary'
  if (t.node === 'verify') return 'success'
  return 'info'
}
</script>

<style scoped>
.trace-panel {
  margin-top: 8px;
  border: 1px solid var(--el-border-color-lighter);
  border-radius: 6px;
  background: var(--el-fill-color-lighter);
}
.trace-head {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
  width: 100%;
  padding: 6px 10px;
  border: 0;
  border-radius: inherit;
  background: transparent;
  cursor: pointer;
  text-align: left;
  font-size: 12px;
  color: var(--el-text-color-secondary);
}
.trace-head .title { font-weight: 600; color: var(--el-text-color-regular); }
.trace-head .chev { transition: transform 0.2s; }
.trace-head .chev.open { transform: rotate(90deg); }
.trace-head .trace-status { margin-left: auto; }
.trace-body { padding: 4px 12px 8px; }
.trace-metrics, .model-calls {
  display: flex; flex-wrap: wrap; gap: 6px 14px; margin-bottom: 8px; font-size: 12px;
}
.trace-metrics > div, .model-calls > div { display: flex; gap: 4px; }
.trace-metrics dt, .model-calls dt { color: var(--el-text-color-secondary); }
.model-calls dd { overflow-wrap: anywhere; }
.no-trace { font-size: 12px; color: var(--el-text-color-secondary); }
.trace-body :deep(.el-timeline) { padding-left: 2px; }
.step-head { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; font-size: 12px; }
.step-head .tool { font-family: ui-monospace, Consolas, monospace; color: var(--el-color-primary); }
.step-head .fail { color: var(--el-color-danger); font-size: 12px; }
.line { margin-top: 2px; font-size: 12px; line-height: 1.5; overflow-wrap: anywhere; }
.line .k { color: var(--el-text-color-secondary); margin-right: 6px; }
.line code { color: var(--el-text-color-regular); }
</style>
