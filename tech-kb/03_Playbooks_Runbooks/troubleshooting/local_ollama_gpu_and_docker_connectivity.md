---
title: 排查手冊：本機 Ollama / GPU / Docker 連線常見問題
tags: [runbook, troubleshooting, ollama, docker, windows, gpu]
status: evergreen
updated: 2026-12-19
---

# 排查手冊：本機 Ollama / GPU / Docker 連線常見問題

環境：Windows、Docker Desktop、桌面版 Ollama（Intel Arc 內顯）、PowerShell 與 Git Bash。

## 速查表

| 症狀 | 可能原因 | 做法 |
|---|---|---|
| `ollama ps` 顯示 `100% CPU` | 內顯被丟棄 | 看 log 有無 `dropping integrated GPU`；設 `OLLAMA_VULKAN=1`、`OLLAMA_IGPU_ENABLE=1`，**完全重啟** Ollama |
| 設了環境變數沒用 | 程序啟動時就讀環境變數 | 結束所有 ollama 程序再啟動；手動 `ollama serve` 時要在同一個 shell 設好變數 |
| 啟動桌面版顯示「existing instance found, exiting」，卻連不上 | 殘留的舊實例 | 結束全部 `ollama*` 程序後重開 |
| 容器連不到主機 Ollama | 位址錯或埠被佔用 | 用 `host.docker.internal:11434`（不是 `docker.internal`）；查埠 |
| 11434 同時被容器與主機佔用 | 容器發佈埠與主機服務衝突 | 停掉其中一邊（`docker compose stop ollama`） |
| `failed to connect to the docker API ... dockerDesktopLinuxEngine` | Docker Desktop 沒在跑 | 啟動 Docker Desktop，等引擎就緒（`docker info`） |
| `docker run -v "$(pwd)/x:/y"` 掛進去是空的 | Git Bash 路徑轉換 | 用相對路徑 `./x:/y` 並加 `MSYS_NO_PATHCONV=1` |
| Python `ZoneInfoNotFoundError: Asia/Taipei` | Windows 沒有 tzdata | 安裝 `tzdata`，或對固定時區（台北 UTC+8）用 `timezone(timedelta(hours=8))` 備援 |
| 模型忘記規則、行為忽然變差 | context 超過 `num_ctx`，system prompt 被截掉 | 看 log 的輸入 token 數；調大 `num_ctx` |
| 工具反覆重試直到被中止 | prompt 沒規範錯誤處理 | 見 [agent_loop_tool_execution](../../01_LLM_Engineering/03_Agents_Workflows/agent_loop_tool_execution.md) |
| 比較題輪數用完 | 只有單台工具 | 增加彙總工具，見 [mcp_protocol_and_tool_design](../../01_LLM_Engineering/03_Agents_Workflows/mcp_protocol_and_tool_design.md) |

## 常用指令

```powershell
# 誰在聽 11434？
Get-NetTCPConnection -LocalPort 11434 -State Listen | Select LocalAddress,OwningProcess

# 模型是否載入、用 GPU 還是 CPU
ollama ps

# Ollama 即時 log / 只看重點
Get-Content "$env:LOCALAPPDATA\Ollama\server.log" -Wait -Tail 30
Select-String "$env:LOCALAPPDATA\Ollama\server.log" -Pattern 'inference compute|dropping|error'

# 看某模型實際的 TEMPLATE（工具呼叫格式）
ollama show --modelfile qwen3:14b

# 容器 log 與 token 統計
docker compose logs -f chatbot
```

## 判斷是 GPU 問題還是模型問題

1. `ollama ps`：PROCESSOR 欄 → CPU / GPU。
2. 直接對 Ollama 的 `/api/generate` 發一次請求，看回傳的 `eval_count / eval_duration`（tokens/秒），排除應用程式因素。
3. 速度正常但答案怪 → 查 context（輸入 token 是否逼近 `num_ctx`）與 system prompt，而不是硬體。

## 相關筆記

* [local_llm_serving_performance](../../01_LLM_Engineering/04_Eval_Optimization/local_llm_serving_performance.md)
* [docker_compose_host_services](../../02_Infra_Architecture/04_Containers_CICD/docker_compose_host_services.md)
