---
title: Monorepo 工程化：pnpm 與 Turborepo 核心概念
tags: [infra, monorepo, pnpm, turborepo, cicd]
status: evergreen
updated: 2026-12-12
---

# Monorepo 工程化：pnpm 與 Turborepo 核心概念

在包含 Web 端（Next.js）、桌面端（Electron）與共享 UI/SDK 套件的現代全端專案中，通常會採用 **pnpm + Turborepo** 進行 Monorepo 管理。以 Infra 視角來看，這個組合等同於 **「支援硬連結快取的套件管理器」+「具備 DAG 拓撲排序與雜湊快取的建置編排器」**。

---

## 1. pnpm 解決了什麼問題？

傳統 `npm` 或早期 `yarn` 在多個子專案（Workspace）下會產生嚴重的磁碟膨脹與幽靈依賴（Phantom Dependencies）問題。

### 核心機制
1. **全局內容尋址儲存（Content-Addressable Store）**：
   * 所有下載過的套件都存放在系統單一的全局目錄（例如 `~/.local/share/pnpm/store`）。
   * 專案中的 `node_modules` 透過**硬連結（Hard Link）**指向全局 Store。即使本機有 10 個專案都用到 React 19，硬碟實際只佔用一份空間，安裝速度極快。
2. **嚴格的依賴隔離（非扁平化 `node_modules`）**：
   * 只有明確寫在該子專案 `package.json` 中的套件，才會建立符號連結（Symlink）暴露在該專案的頂層 `node_modules` 下，徹底杜絕「程式碼意外引用了某個間接依賴，上線後卻找不到套件」的幽靈依賴問題。
3. **Workspace 協議與 Catalog（`pnpm-workspace.yaml`）**：
   * 透過 `workspace:*` 語法，讓 `apps/web` 直接引用本地的 `packages/ui`，修改共享元件即時生效，無需發布到 npm registry。
   * 透過 `catalog:` 集中管理跨專案的套件版本號，確保所有子專案的 TypeScript 或 React 版本完全一致。

---

## 2. Turborepo 解決了什麼問題？

當 Monorepo 裡有十幾個 `apps/` 與 `packages/` 時，手動依序執行 `build`、`lint`、`test` 會非常緩慢且容易因依賴順序出錯。`turbo.json` 負責接管整個任務編排（Task Orchestration）。

### 核心機制
1. **任務依賴圖（DAG 拓撲排序）**：
   * 在 `turbo.json` 中設定 `"dependsOn": ["^build"]`（`^` 代表拓撲依賴）。
   * 當執行 `turbo run build` 時，Turbo 會自動分析套件相依關係，先並行編譯底層的 `packages/shared` 與 `packages/ui`，完成後才自動啟動上層 `apps/web` 的編譯。
2. **內容雜湊與增量快取（Computation Caching）**：
   * Turbo 會計算每個套件的「原始碼檔案內容 + 環境變數 + 依賴套件的雜湊值」作為 Cache Key。
   * **Cache Hit（命中快取）**：若某個子套件自上次建置後完全沒有改動，Turbo 會直接跳過執行，並在數十毫秒內把上次的編譯產物（如 `.next/` 或 `dist/`）與終端機 Log 還原出來（顯示 `FULL TURBO`）。
   * 在 CI/CD 環境中甚至可以開啟 Remote Caching，讓團隊成員共享同一份建置快取。

---

## 3. 常用維運指令速查

| 目的 | 指令 | 說明 |
| :--- | :--- | :--- |
| 安裝整個 Monorepo 依賴 | `pnpm install` | 讀取 `pnpm-lock.yaml` 並建立硬連結 |
| 僅對特定子專案裝套件 | `pnpm --filter @multica/web add zod` | 只在 `apps/web` 安裝 `zod` |
| 啟動全專案開發模式 | `pnpm dev` (底層呼叫 `turbo run dev`) | 並行啟動前端、API 與監聽共享套件變更 |
| 執行全專案建置與型別檢查 | `pnpm build` | 依照 DAG 順序建置，未改動模組直接走快取 |

---

## 相關筆記
* 上層案例：[00_architecture_overview](../../05_Case_Studies/multica_ai/00_architecture_overview.md)（前端與桌面端：`apps/web`、`apps/desktop`、`packages/`）
