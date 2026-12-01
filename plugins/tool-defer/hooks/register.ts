import type { Register } from 'claude-code'

// Artifact の説明文（約 1.2 万トークン）を、使うときだけ（ToolSearch のあと）読み込ませる。
export const register: Register = (on) => {
  on('tool.describe', { tool: 'Artifact' }, async ($, e, next) => ({
    ...(await next(e)),
    isDeferred: true,
  }))
}
