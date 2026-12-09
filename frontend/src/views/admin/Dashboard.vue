<template>
  <!-- 统计仪表盘（仅 admin）：概览卡片 + 问答趋势/Top 查询/反馈图表 -->
  <div class="page">
    <!-- 概览指标卡片 -->
    <el-row :gutter="16" class="cards">
      <el-col v-for="c in cardList" :key="c.label" :span="6">
        <el-card shadow="hover">
          <div class="card-value">{{ c.value }}</div>
          <div class="card-label">{{ c.label }}</div>
        </el-card>
      </el-col>
    </el-row>

    <!-- Agent 指标卡片 -->
    <el-row :gutter="16" class="cards">
      <el-col v-for="c in agentCards" :key="c.label" :span="6">
        <el-card shadow="hover">
          <div class="card-value">{{ c.value }}</div>
          <div class="card-label">{{ c.label }}</div>
        </el-card>
      </el-col>
    </el-row>

    <!-- 图表区 -->
    <el-row :gutter="16" class="charts">
      <el-col :span="10">
        <el-card header="近 7 日问答量趋势">
          <div ref="trendChart" class="chart"></div>
        </el-card>
      </el-col>
      <el-col :span="7">
        <el-card header="知识库命中率">
          <div ref="hitChart" class="chart"></div>
        </el-card>
      </el-col>
      <el-col :span="7">
        <el-card header="Agent 路由分布">
          <div ref="routeChart" class="chart"></div>
        </el-card>
      </el-col>
    </el-row>
    <el-row :gutter="16" class="charts">
      <el-col :span="12">
        <el-card header="Top 5 高频查询">
          <div ref="topChart" class="chart"></div>
        </el-card>
      </el-col>
      <el-col :span="12">
        <el-card header="用户反馈占比">
          <div ref="feedbackChart" class="chart"></div>
        </el-card>
      </el-col>
    </el-row>
  </div>
</template>

<script setup>
// 仪表盘：GET /admin/stats → ECharts 五图（配色跟随 Element Plus 主题变量）
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import * as echarts from 'echarts'
import request from '../../api/request'
import { theme } from '../../composables/useTheme'

const stats = ref(null)
const trendChart = ref()
const hitChart = ref()
const topChart = ref()
const feedbackChart = ref()
const routeChart = ref()
let charts = []

// 概览卡片数据
const cardList = computed(() => {
  const s = stats.value
  if (!s) return []
  return [
    { label: '注册用户', value: s.overview.user_count },
    { label: '知识库文档', value: s.overview.document_count },
    { label: '问答次数', value: s.quality.total_queries },
    { label: '命中率', value: (s.quality.hit_rate * 100).toFixed(1) + '%' }
  ]
})

// Agent 指标卡片（兼容未产生 Agent 数据的旧库）
const agentCards = computed(() => {
  const s = stats.value
  if (!s) return []
  const a = s.agent || {}
  return [
    { label: 'Agent 运行次数', value: a.runs ?? 0 },
    { label: '平均工具步数', value: a.avg_steps ?? 0 },
    { label: '工具成功率', value: ((a.tool_success_rate || 0) * 100).toFixed(1) + '%' },
    { label: 'P95 延迟', value: (a.p95_latency_ms ?? 0) + 'ms' }
  ]
})

/** 读取 Element Plus 主题变量，保证图表颜色与当前主题一致 */
function cssVar(name, fallback) {
  return getComputedStyle(document.documentElement).getPropertyValue(name).trim() || fallback
}

/** 当前主题下的图表配色 */
function palette() {
  return {
    primary: cssVar('--el-color-primary', '#409eff'),
    success: cssVar('--el-color-success', '#67c23a'),
    warning: cssVar('--el-color-warning', '#e6a23c'),
    danger: cssVar('--el-color-danger', '#f56c6c'),
    info: cssVar('--el-color-info', '#909399'),
    textPrimary: cssVar('--el-text-color-primary', '#303133'),
    textSecondary: cssVar('--el-text-color-secondary', '#909399'),
    border: cssVar('--el-border-color-light', '#e4e7ed'),
    bg: cssVar('--el-bg-color-overlay', '#ffffff')
  }
}

/** 所有图表共用的基础配置：透明背景 + 跟随主题的文字与 tooltip */
function baseOption(p) {
  return {
    backgroundColor: 'transparent',
    textStyle: { color: p.textPrimary },
    tooltip: {
      backgroundColor: p.bg,
      borderColor: p.border,
      textStyle: { color: p.textPrimary }
    }
  }
}

/** 坐标轴样式（文字/轴线/网格线跟随主题） */
function axisStyle(p) {
  return {
    axisLabel: { color: p.textSecondary },
    axisLine: { lineStyle: { color: p.border } },
    splitLine: { lineStyle: { color: p.border } }
  }
}

function resizeCharts() {
  charts.forEach((c) => c.resize())
}

onMounted(async () => {
  window.addEventListener('resize', resizeCharts)
  stats.value = await request.get('/admin/stats')
  renderCharts()
})

// 主题切换时销毁并按新配色重建图表（ECharts 不会自动读取 CSS 变量）
watch(theme, async () => {
  if (!stats.value) return
  await nextTick()
  disposeCharts()
  renderCharts()
})

onUnmounted(() => {
  window.removeEventListener('resize', resizeCharts)
  disposeCharts()
})

/** 销毁全部图表实例 */
function disposeCharts() {
  charts.forEach((c) => c.dispose())
  charts = []
}

/** 渲染五张图表 */
function renderCharts() {
  const s = stats.value
  const p = palette()

  // 1. 近 7 日问答量趋势（折线）
  const trend = echarts.init(trendChart.value)
  trend.setOption({
    ...baseOption(p),
    tooltip: { ...baseOption(p).tooltip, trigger: 'axis' },
    xAxis: {
      type: 'category', data: s.trend.map((t) => t.date),
      ...axisStyle(p), splitLine: { show: false }
    },
    yAxis: { type: 'value', minInterval: 1, ...axisStyle(p), axisLine: { show: false } },
    series: [{
      type: 'line', smooth: true, areaStyle: { opacity: 0.15 },
      itemStyle: { color: p.primary }, lineStyle: { color: p.primary },
      data: s.trend.map((t) => t.count)
    }]
  })

  // 2. 命中率仪表盘
  const hit = echarts.init(hitChart.value)
  hit.setOption({
    ...baseOption(p),
    series: [{
      type: 'gauge', startAngle: 200, endAngle: -20,
      progress: { show: true, width: 14, itemStyle: { color: p.primary } },
      axisLine: { lineStyle: { width: 14, color: [[1, p.border]] } },
      axisTick: { show: false }, splitLine: { show: false }, axisLabel: { show: false },
      pointer: { show: false }, title: { show: false },
      detail: { fontSize: 28, formatter: '{value}%', offsetCenter: [0, 0], color: p.textPrimary },
      data: [{ value: (s.quality.hit_rate * 100).toFixed(1) }]
    }]
  })

  // 3. Top 5 查询（横向柱状）
  const top = echarts.init(topChart.value)
  top.setOption({
    ...baseOption(p),
    tooltip: { ...baseOption(p).tooltip, trigger: 'axis' },
    xAxis: { type: 'value', minInterval: 1, ...axisStyle(p) },
    yAxis: {
      type: 'category', inverse: true,
      data: s.top_queries.map((q) => q.query.slice(0, 12)),
      ...axisStyle(p), splitLine: { show: false }
    },
    series: [{
      type: 'bar', barMaxWidth: 18,
      data: s.top_queries.map((q) => q.count),
      itemStyle: { color: p.success }
    }]
  })

  // 4. 反馈占比（饼图）
  const fb = echarts.init(feedbackChart.value)
  fb.setOption({
    ...baseOption(p),
    tooltip: { ...baseOption(p).tooltip, trigger: 'item' },
    legend: { bottom: 0, textStyle: { color: p.textSecondary } },
    series: [{
      type: 'pie', radius: ['40%', '65%'],
      label: { color: p.textPrimary },
      data: [
        { name: '点赞', value: s.feedback.like, itemStyle: { color: p.success } },
        { name: '点踩', value: s.feedback.dislike, itemStyle: { color: p.danger } }
      ]
    }]
  })

  // 5. Agent 路由分布（环形图）
  const ROUTE_LABEL = {
    chitchat: '闲聊', kb_simple: '单跳知识', business: '业务办理',
    multi_hop: '多跳对比', rag: '原 RAG', cache: '缓存', agent: 'Agent'
  }
  const route = echarts.init(routeChart.value)
  route.setOption({
    ...baseOption(p),
    tooltip: { ...baseOption(p).tooltip, trigger: 'item' },
    legend: { bottom: 0, textStyle: { color: p.textSecondary } },
    color: [p.primary, p.success, p.warning, p.danger, p.info, '#8e7cc3', '#36cfc9'],
    series: [{
      type: 'pie', radius: ['40%', '65%'],
      label: { color: p.textPrimary },
      data: (s.agent?.routes || []).map((r) => ({
        name: ROUTE_LABEL[r.route] || r.route,
        value: r.count
      }))
    }]
  })

  charts = [trend, hit, top, fb, route]
}
</script>

<style scoped>
.page { padding: 24px; }
.cards { margin-bottom: 16px; }
.card-value { font-size: 28px; font-weight: 600; color: var(--el-text-color-primary); }
.card-label { color: var(--el-text-color-secondary); margin-top: 4px; }
.charts { margin-bottom: 16px; }
.chart { height: 280px; }
</style>
