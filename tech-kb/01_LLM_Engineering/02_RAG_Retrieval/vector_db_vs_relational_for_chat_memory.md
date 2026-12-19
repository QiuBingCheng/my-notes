---
title: 對話記憶要用向量資料庫還是關聯式資料庫（Qdrant vs. SQLite / PostgreSQL）
tags: [rag, vector-db, qdrant, sqlite, postgres, conversation-memory]
status: evergreen
updated: 2026-12-19
---

# 對話記憶：向量資料庫 vs. 關聯式資料庫

## 結論

| 需求 | 選擇 |
|---|---|
| 單次、連續的對話（照時間順序還原） | **SQLite / PostgreSQL**：不需要向量庫 |
| 要「跨對話、跨使用者」依**語意**找過去的內容 | 向量資料庫（例如 Qdrant）+ Embedding |

單次連續對話重視的是**嚴格的時間順序**，不是**語意相似度**。用關聯式資料庫：

- 還原對話就是「依時間取最近 N 則」，簡單可靠。
- 省下每則訊息的 Embedding 推論延遲與向量庫的維運成本。

## 向量庫真正有價值的情境

把對話當成「可檢索的知識」時，向量庫才有意義：

1. **知識沉澱與經驗複用**：跨使用者檢索過去解決過的類似問題。
2. **跨時段、多專案的長期記憶**：依 `user_id` 過濾，開新對話也能喚起相關背景。
3. **模糊回憶搜尋**：用自然語言找同義詞或概念相近的歷史討論。
4. **問題聚類分析**：挖掘高頻問題與模型常失敗的盲區，回饋給工具與 Prompt 設計。

## 常見的組合

不是二選一：

- **關聯式資料庫**：保存完整、有序的對話（真相來源，用來還原與顯示）。
- **向量庫**：只對「值得被檢索」的內容（摘要、結論、問答對）建立 Embedding，當作檢索索引。
- 檢索結果放進 Prompt 時，同樣受 context window 限制，見 [conversation_history_and_persistence](../03_Agents_Workflows/conversation_history_and_persistence.md)。

## 相關筆記

* 對話歷史與持久化：[conversation_history_and_persistence](../03_Agents_Workflows/conversation_history_and_persistence.md)
* 儲存模式：[sqlite_fixed_dataset_pattern](../../02_Infra_Architecture/02_Databases_Storage/sqlite_fixed_dataset_pattern.md)
