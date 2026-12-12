---
title: Multica-AI 技術分享簡報大綱
tags: [presentation, outline, multica, agent-platform, infra]
status: draft
related_note: 05_Case_Studies/multica_ai/00_architecture_overview.md
suggested_path: 04_Presentations/marp_sources/multica_ai_tech_talk_outline.md
updated: 2026-12-12
---

# Multica-AI 技術分享簡報大綱

* **預估時長**：20–25 分鐘（共 10 頁）
* **分享策略**：先呈現應用場景與工作流建立共鳴，再切入底層隔離與效能亮點，最後收斂到可複用的工程模式。
* **建議存放位置**：
  * 簡報原稿（Markdown / Marp）：`04_Presentations/marp_sources/multica_ai_tech_talk.md`
  * 成品簡報（PPTX / PDF）：`04_Presentations/decks/multica_ai_tech_talk.pptx`

---

## Part 1：開場與應用方法（What & How to Use）

### 第 1 頁：封面
* **主標題**：從本機 CLI 到協作 Agent 團隊
* **副標題**：以開源專案 Multica 為例，拆解多 Agent 並行開發的應用與工程設計
* **視覺重點**：簡潔背景搭配系統核心關鍵字（Managed Agents、Worktree Isolation、Control / Runtime Plane）。

### 第 2 頁：痛點切入 — 單兵 CLI 在團隊協作的瓶頸
* **核心論點**：本機 CLI 編碼工具（如 Claude Code、Codex）單點能力強，但缺乏多工平行與協作治理。
* **常見痛點**：
  * 同時處理多個任務時，進度分散、狀態難以非同步追蹤。
  * 多個 Agent 共用同一個工作目錄，容易發生分支切換衝突與檔案覆蓋。
* **破題概念**：引出 **Managed Agents Platform（託管式智能體平台）** 的定位。

### 第 3 頁：應用工作流 — 把 Coding Agent 當成非同步隊友
* **標準操作閉環**：
  1. **建立與派發任務**：在介面建立 Issue / 任務並指派給 Agent。
  2. **本機隔離執行**：本機 Daemon 領取任務，建立獨立工作區並喚起 CLI。
  3. **即時進度與日誌追蹤**：前端即時查看執行狀態與終端輸出，不需全程盯盤。
  4. **產出與審核**：任務完成後產出對應分支或變更，由人工進行 Code Review。
* **視覺重點**：橫向流程圖（Issue 派發 $\rightarrow$ 隔離執行 $\rightarrow$ 即時串流 $\rightarrow$ 結果審核）。

### 第 4 頁：系統全景圖 — 三層平面分工
* **核心架構拆解**：
  * **UI Plane（Next.js / Electron）**：任務管理介面、即時狀態與日誌呈現，透過 Monorepo 共用元件。
  * **Control Plane（Go + PostgreSQL 17 + WebSocket）**：負責任務狀態機、資料持久化與雙向即時通訊調度。
  * **Runtime Plane（Local Daemon）**：駐留於本機的守護進程，負責倉庫快取、環境隔離與 CLI 進程管理。
* **視覺重點**：三層平面架構圖，標示各層之間的通訊邊界。

---

## Part 2：核心技術亮點（Under the Hood）

### 第 5 頁：技術亮點一 — Bare Repo + Git Worktree 實現零衝突並行
* **解決什麼問題**：避免多個 Agent 同時操作同一份程式碼時的 `checkout` 衝突，同時降低重複 `git clone` 的時間與磁碟成本。
* **核心做法**：
  * **共用 Bare Repository**：本機維護一份純 Git 歷史庫作為基底，集中管理物件與執行增量更新。
  * **動態建立 Git Worktree**：每個任務切出獨立沙盒目錄與分支，共用底層歷史物件，啟動快且磁碟開銷低。
* **生活類比**：共用圖書館藏書庫（Bare Repo）＋ 每位 Agent 獨立借閱桌（Worktree）。

### 第 6 頁：技術亮點二 — 細節防呆設計（Exclude、鎖定與回收）
* **核心論點**：自動化執行環境最容易壞在邊界條件，防呆機制決定系統穩定度。
* **三大防呆細節**：
  1. **`.git/info/exclude` 排除上下文檔**：排除 `CLAUDE.md`、`AGENTS.md` 等動態注入檔案，避免污染 PR 且不更動專案 `.gitignore`。
  2. **Repo 層級互斥鎖**：保護短暫的 `fetch` 與 `worktree add/remove` 元資料操作，避免並行競爭。
  3. **生命週期回收與孤兒清理**：任務結束或異常重啟後回收 Worktree，防止磁碟空間累積洩漏。

### 第 7 頁：技術亮點三 — Warm Session Pool 壓低冷啟動延遲
* **解決什麼問題**：每次任務都重新啟動 CLI 並載入設定與上下文，會帶來明顯的啟動等待時間。
* **核心做法**：
  * 將執行指令、啟動參數、MCP 設定與模型等條件雜湊成唯一指紋。
  * 保留符合指紋的閒置進程於池中待命，讓後續相近任務直接複用，縮短首次回應延遲。

### 第 8 頁：技術亮點四 — 即時通訊與型別安全的資料層
* **雙向 WebSocket + Go 並發模型**：
  * 維持前端與本機 Daemon 的雙向連線，處理任務派發、狀態推播、心跳與斷線重連。
* **PostgreSQL 17 + `sqlc`**：
  * 以原生 SQL 撰寫查詢語句（含向量檢索場景），透過程式碼生成產出型別安全的 Go 存取層，兼顧查詢掌控力與型別安全。

---

## Part 3：總結與落地啟示（Takeaways）

### 第 9 頁：跨領域可複用的架構模式
* **控制面與執行面分離**：將排程/狀態管理與實際重負載執行環境解耦，方便擴充與維運。
* **資源池化與隔離並重**：對重資源（Git 歷史庫、CLI Session）做快取與池化，對有狀態工作區做沙盒隔離。
* **自動化流程必備「防呆與清理」**：任何自動產生檔案或建立暫存目錄的流程，都要設計排除規則與回收機制。

### 第 10 頁：延伸學習與 Q&A
* **原始碼切入建議**：
  * 執行環境與倉庫管理：`server/internal/daemon/`、`repocache/`
  * 即時通訊與狀態同步：`server/internal/realtime/`、`daemonws/`
* **開放討論與 Q&A**：歡迎針對多 Agent 隔離策略、本機 Daemon 維運或系統架構交換經驗。