---
title: Docker Compose 與主機服務：網路、profile、唯讀掛載
tags: [docker, docker-compose, networking, host-docker-internal, volumes, windows]
status: evergreen
updated: 2026-12-19
---

# Docker Compose 與主機服務：網路、profile、唯讀掛載

## 1. 容器網路的位址觀念

| 情境 | 用什麼位址 | 原因 |
|---|---|---|
| 容器連容器（同一個 compose） | **service name**，例如 `http://mcp-server:8001/mcp` | Compose 內建 DNS |
| 容器連「主機上」的服務 | `host.docker.internal`，例如 `http://host.docker.internal:11434` | 容器內的 `localhost` 是容器自己 |
| 瀏覽器連容器 | `http://localhost:<映射埠>` | 靠 `ports:` 發佈 |
| 服務綁定位址 `0.0.0.0` | 是「監聽所有介面」，**不是**要輸入的網址 | |

- Linux 上 `host.docker.internal` 預設不存在，要在服務加 `extra_hosts: ["host.docker.internal:host-gateway"]`；Docker Desktop 內建。
- 常見錯字：`docker.internal`（少了 `host.`），會連不上。

## 2. 把某個服務搬到主機：用 profile 保留備用

動機：容器內的服務需要主機資源（例如容器用不到內顯 GPU，見 [local_llm_serving_performance](../../01_LLM_Engineering/04_Eval_Optimization/local_llm_serving_performance.md)）。

做法：

- 用環境變數決定連線目標：`OLLAMA_HOST: ${OLLAMA_URL:-http://host.docker.internal:11434}`。
- 原本的容器版服務與其一次性任務（例如下載模型）加上 `profiles: ["docker-ollama"]`，**預設不啟動**，需要時 `docker compose --profile docker-ollama up -d` 並覆蓋 `OLLAMA_URL`。
- 移除其他服務對它的 `depends_on`。

注意：

- **埠衝突**：容器發佈 11434 與主機程序監聽同一埠，兩邊同時存在行為不確定，切換前先停掉另一邊。
- **安全**：把主機服務設成 `0.0.0.0` 會讓區網也連得到（常常沒有認證）。Docker Desktop 通常能連到綁在 `127.0.0.1` 的主機服務，連不上才放寬（此點需在自己的環境驗證）。
- **資料不共用**：主機上的服務與容器 volume 是兩份儲存（例如模型要各自下載）。

## 3. 唯讀掛載共用資料

共用的資料檔（例如 SQLite）以 bind mount 加 `:ro` 掛給只需讀取的服務：

```yaml
volumes:
  - ./data:/data:ro
environment:
  DATA_DB: /data/app.db
```

- 多個服務可各自唯讀掛載同一份資料，彼此獨立、不會誤改。
- 資料不存在時服務會啟動失敗，要在文件寫明「先跑 seed 腳本」。
- 對應的程式也以唯讀方式開啟資料庫，見 [sqlite_fixed_dataset_pattern](../02_Databases_Storage/sqlite_fixed_dataset_pattern.md)。

## 4. 其他備忘

- **映像內的程式要重新 build**：程式碼是 `COPY` 進映像的，改了要 `docker compose up --build -d <service>`；**新增檔案時 Dockerfile 的 `COPY` 也要加**，否則容器內找不到。
- **健康檢查**：`healthcheck` + `depends_on: condition: service_healthy` 控制啟動順序；沒有 curl 的精簡映像可用 `python -c "import urllib.request; ..."`。
- **volume**：命名 volume（資料庫、模型）讓容器重建後資料仍在。
- **一次性容器跑測試**：`docker compose run --rm --no-deps -v ./tests:/app/tests <service> python -m unittest ...`，用 bind mount 把測試掛進去，不必打包進映像。
- **Windows + Git Bash**：`-v "$(pwd)/x:/y"` 的路徑會被 MSYS 轉換，結果掛進去是空資料夾；用相對路徑 `./x:/y`，並加 `MSYS_NO_PATHCONV=1`。

## 相關筆記

* 排查流程：[local_ollama_gpu_and_docker_connectivity](../../03_Playbooks_Runbooks/troubleshooting/local_ollama_gpu_and_docker_connectivity.md)
