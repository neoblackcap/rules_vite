# rules_vite vs rules_rollup 设计对比

本文对比 `rules_vite` 与 [`aspect-build/rules_rollup`](https://github.com/aspect-build/rules_rollup) 在核心设计上的差异。

---

## 1. 工具链机制

| 维度 | rules_rollup | rules_vite |
|------|-------------|------------|
| **工具链规则** | 无。Rollup 二进制由用户在 `node_modules` 中提供 | 无。Vite 由用户在 `deps` 中提供 |
| **工具来源** | 依赖用户的 `node_modules`（用户需自行安装 rollup） | 依赖用户的 `node_modules`（用户需自行安装 vite） |
| **工具获取方式** | 规则通过 `directory_path` + `js_binary` 从 node_modules 中找到 rollup 并生成可执行文件 | 宏从 `deps` 中找到 Vite（按 label name 匹配），创建 per-target `js_binary` 包装 launcher + Vite |

**核心差异**：两者都依赖用户的 node_modules，但 rules_rollup 通过 `directory_path` 查找二进制路径，rules_vite 通过 label name 匹配 Vite 包并将其作为 `js_binary` 的 data。

---

## 2. 入口模型

| 维度 | rules_rollup | rules_vite |
|------|-------------|------------|
| **入口属性** | `entry_point` / `entry_points`（JS 文件） | `config`（`vite.config.ts`/`.js`/`.mjs`） |
| **入口解析** | Rollup 直接消费 JS 入口文件 | Vite 从 config 文件的 `root` 目录解析 `index.html`，再从 HTML 推导 JS 入口 |
| **TS → JS 映射** | 自动：将 `.ts` 入口映射到对应的 `.mjs` 输出（配合 `ts_library`） | 不适用：Vite 内部处理 TS 编译 |

**核心差异**：Rollup 是"入口驱动"的 bundler，规则直接指定入口文件；Vite 是"配置驱动"的构建工具，规则必须提供配置文件，入口由 Vite 内部解析。

---

## 3. 配置处理

| 维度 | rules_rollup | rules_vite |
|------|-------------|------------|
| **配置传递** | `--config <path>` 作为 CLI 参数传给 rollup | Launcher 程序化加载 config → 合并 rule 选项 → 传 `configFile: false` 给 `vite.build()` |
| **配置覆盖** | 用户通过 `args` 属性传 CLI 参数覆盖 | 规则选项（`logLevel`、`outDir`、`root`、`mode`）在合并时覆盖 config 中的同名值 |
| **双重加载防护** | 不适用 | `configFile: false` 防止 Vite 重新从磁盘读取 config，避免插件实例重复（如 plugin-vue 解析自身输出） |

**核心差异**：rules_rollup 走 CLI 参数路线（简单直接）；rules_vite 走程序化 API 路线（需要 launcher 做 config 加载、合并、cwd 管理）。

---

## 4. node_modules 解析

| 维度 | rules_rollup | rules_vite |
|------|-------------|------------|
| **来源** | 用户提供 `node_modules` label，规则通过 `directory_path` + `js_binary` 拼接路径 | 宏从 deps 中提取 Vite，创建 per-target `js_binary`；launcher 在运行时动态创建 node_modules 符号链接 |
| **用户依赖** | 用户在 `deps` 中提供 JsInfo，rollup 直接从 bin 目录解析 | 规则从 JsInfo 源文件路径推导包目录（`_user_packages_from_sources`），launcher 将其链接到项目 node_modules |
| **布局无关性** | 依赖 rules_js 的 node_modules 链接机制 | 显式处理 pnpm store 的 flat/shared 两种布局（`s` 目录修复） |

**核心差异**：rules_rollup 依赖 rules_js 的标准链接机制；rules_vite 在 launcher 中自建 node_modules 链接逻辑，因为 Vite 需要在其 config 加载阶段就能解析模块（而 rollup 不需要）。

---

## 5. 输出模型

| 维度 | rules_rollup | rules_vite |
|------|-------------|------------|
| **输出类型** | 单文件（`--output.file`）或目录（`--output.dir`），由 `output_dir` 属性控制 | 始终为目录（`declare_directory`），Vite 的 build 天然输出目录 |
| **声明输出** | `_rollup_outs` 声明具名输出文件（`name.js`、`name.js.map`） | 单一目录 artifact，无具名文件声明 |
| **Sourcemap** | `sourcemap` 属性（inline/hidden/true/false） | 不暴露，由 vite.config 控制 |

---

## 6. Launcher 架构

| 维度 | rules_rollup | rules_vite |
|------|-------------|------------|
| **执行方式** | 直接调用 rollup CLI（per-target `js_binary` → `rollup` 可执行文件） | 自定义 `launcher.js` 包装 Vite 程序化 API（per-target `js_binary` → launcher） |
| **Launcher 职责** | 无（rollup CLI 自包含） | ① 链接 node_modules ② chdir 到项目根 ③ 设置 NODE_PATH ④ 加载 config ⑤ 合并选项 ⑥ 调用 `vite.build()` |
| **Per-target js_binary** | 是——每个 rollup target 创建自己的 `js_binary` | 是——每个 vite_build target 创建自己的 `js_binary` |

**核心差异**：rules_rollup 是一条直线（CLI in → bundle out）；rules_vite 有一个中间层（launcher），因为 Vite 的程序化 API 需要 cwd、config 加载、node_modules 就绪等前置条件。

---

## 7. 依赖集成

| 维度 | rules_rollup | rules_vite |
|------|-------------|------------|
| **JsInfo 消费** | `gather_files_from_js_infos` 收集源文件作为输入 | 同样收集，但额外从源文件路径推导包目录用于 node_modules 链接 |
| **npm_sources** | 从 `srcs` 收集（不含 deps，因为被打包） | 从 `srcs + deps` 收集 |
| **runfiles** | 不传播 deps 的 runfiles（因为打包后不需要） | 传播 `srcs + deps` 的 runfiles |

---

## 8. 模块系统（bzlmod）

| 维度 | rules_rollup | rules_vite |
|------|-------------|------------|
| **MODULE.bazel** | 简单声明依赖，npm 翻译为 dev_dependency | 声明运行时依赖，npm 翻译为运行时依赖 |
| **工具链注册** | 无 module_extension | 无 module_extension（已移除） |
| **版本管理** | 用户在自己的 MODULE.bazel 中管理 rollup 版本 | 用户管理自己的 Vite 版本（通过自己的 npm setup） |

---

## 总结

| | rules_rollup | rules_vite |
|---|---|---|
| **设计哲学** | 薄包装：CLI 优先，最小介入 | 深集成：API 优先，launcher 做重活 |
| **工具链** | 用户提供 | 用户提供 |
| **入口** | JS 文件 | config 文件 |
| **配置** | CLI 参数 | 程序化合并 |
| **node_modules** | 依赖 rules_js 标准机制 | launcher 自建链接 |
| **公开 API** | macro（`rollup`） | macro（`vite_build`） |
| **Per-target js_binary** | 是 | 是 |
| **复杂度** | 低（~200 行 bzl） | 高（~300 行 bzl + 150 行 JS launcher） |

rules_vite 的设计复杂度主要来自 Vite 本身的架构特点：配置驱动、需要 cwd 上下文、config 加载阶段就需要模块解析——这些都要求一个中间 launcher 层来桥接 Bazel 的沙盒执行模型和 Vite 的运行时假设。rules_rollup 则因为 Rollup 的 CLI-first 设计，可以走一条更简洁的路径。

---

## 附录：Macro vs Rule 架构

两个项目的公开 API 都是 **macro**，而非 rule。Macro 在分析时展开，创建辅助 target，然后委托给内部 rule 执行实际构建逻辑。

**rules_rollup** 的 `rollup` macro：
```python
def rollup(name, node_modules, ...):
    directory_path(...)        # 辅助 target：定位 rollup 二进制路径
    js_binary(...)             # per-target：生成 rollup 可执行文件
    _rollup(...)               # 内部 rule：执行 rollup 构建
```

**rules_vite** 的 `vite_build` macro：
```python
def vite_build(name, deps, ...):
    js_binary(...)             # per-target：包装 launcher.js + Vite
    _vite_build(...)           # 内部 rule：执行 vite 构建
```

两者模式一致：macro 创建 per-target `js_binary`，然后委托给内部 rule。`rules_rollup` 的 macro 额外创建 `directory_path` target 来定位 rollup 二进制路径；`rules_vite` 的 macro 直接从 deps 中按 label name 匹配 Vite 包。
