/**
 * 认证状态（Pinia）：token / 用户信息 / 角色。
 * 在此维护登录后的用户态。
 */
import { defineStore } from 'pinia'
import { AUTH_TOKEN_KEY, AUTH_USER_KEY } from '../storage'

export const useAuthStore = defineStore('auth', {
  state: () => ({
    token: localStorage.getItem(AUTH_TOKEN_KEY) || '',
    user: JSON.parse(localStorage.getItem(AUTH_USER_KEY) || 'null')
  }),
  getters: {
    isLoggedIn: (state) => !!state.token,
    isAdmin: (state) => state.user?.role === 'admin',
    mustChangePassword: (state) => !!state.user?.must_change_password
  },
  actions: {
    /** 登录成功后持久化 token 与用户信息 */
    setAuth(token, user) {
      this.token = token
      this.user = user
      localStorage.setItem(AUTH_TOKEN_KEY, token)
      localStorage.setItem(AUTH_USER_KEY, JSON.stringify(user))
    },
    /** 修改密码成功后清除强制改密标记 */
    clearPasswordChangeFlag() {
      if (!this.user) return
      this.user = { ...this.user, must_change_password: false }
      localStorage.setItem(AUTH_USER_KEY, JSON.stringify(this.user))
    },
    /** 退出登录，清理本地状态 */
    logout() {
      this.token = ''
      this.user = null
      localStorage.removeItem(AUTH_TOKEN_KEY)
      localStorage.removeItem(AUTH_USER_KEY)
    }
  }
})
