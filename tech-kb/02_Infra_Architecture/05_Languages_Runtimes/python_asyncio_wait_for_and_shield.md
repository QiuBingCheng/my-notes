---
title: Python asyncio：wait_for 與 shield 的取消機制
tags: [infra, python, asyncio, concurrency, cancellation, timeout]
status: evergreen
updated: 2026-12-26
---

# Python asyncio：`wait_for` 與 `shield` 的取消機制

> 聚焦兩個函式本身的運作、**取消如何傳遞**（cancellation propagation）與常見陷阱。實際應用：[human_in_the_loop_tool_confirmation](../../01_LLM_Engineering/03_Agents_Workflows/human_in_the_loop_tool_confirmation.md)（等使用者確認的心跳迴圈）。

## 0. 先備觀念（不熟的人先看這段）

| 名詞 | 一句話 |
|---|---|
| 事件迴圈 (event loop) | 單執行緒的排程員：誰在等 I/O 就先放著，輪流跑能跑的 |
| Coroutine | `async def` 呼叫後得到的「還沒開始跑的工作」；要 `await` 或包成 Task 才會跑 |
| Task | 已排進事件迴圈、正在被執行的 Coroutine |
| Future | 「還沒有、但承諾之後會有的值」，像一次性信箱：等的人 `await`，送的人 `set_result()` |
| 取消 (cancel) | 對 Task／Future 呼叫 `.cancel()`：Task 會在下個 `await` 點被丟入 `CancelledError`；Future 則直接變成 `cancelled` 狀態 |

重點：**取消是會「往下傳」的**。外層被取消，通常會一路取消它正在等的內層。`wait_for` 與 `shield` 的差別，就在這條傳遞線。

---

## 1. `asyncio.wait_for(aw, timeout)`：限時等待器

### 職責
替一個 awaitable（Coroutine、Task 或 Future）設**最長等待時間**。時限內完成就回傳結果；超時就拋 `asyncio.TimeoutError`，並**主動取消內層**。

### 運作模型：`wait_for` 是「限時的監聽器」

它不做事，只**盯著** `fut`，同時**掐著時間**。概念上是四個動作（實際實作依 Python 版本不同，3.12 起改用 `asyncio.timeout()`，但行為等價）：

1. 找出正在等的人（waiter，通常是 `current_task()`）。
2. 設定計時器：`timer = loop.call_later(timeout, on_timeout)`。
3. 替 `fut` 掛上完成回呼：`fut.add_done_callback(...)`。
4. 然後睡著，等下面三種事情**誰先發生**：

| 誰先發生 | 發生什麼 | 對外結果 |
|---|---|---|
| ① `fut` 先完成（`set_result` / `set_exception`） | 回呼先 `timer.cancel()`，再喚醒 waiter | 正常回傳結果，或重拋 `fut` 的例外 |
| ② 計時器先到點 | `on_timeout` 對 **`fut.cancel()`**（若 `fut` 已完成則回傳 `False`、什麼都不做），等取消落地 | 拋出 `asyncio.TimeoutError` |
| ③ 外層有人取消「正在跑 `wait_for` 的那個 Task」 | 先清掉計時器，再把 `cancel()` **轉發給 `fut`** | 拋出 `CancelledError` |

關鍵在 ②：**逾時時 `wait_for` 會順手取消 `fut`**——這是預設行為，不是 bug，因為它假設「逾時＝這件事不用做了」。

#### 加上 `shield` 之後，改變的只有「往下傳」那一步

`shield` 在 `fut` 外面多包一層殼（`outer`），`wait_for` 盯的是**殼**，不是 `fut`：

| 情況 | 沒有 `shield` | 有 `shield` |
|---|---|---|
| ② 逾時 | 取消的是 `fut`（連根拔掉） | 只取消**殼**；`fut` 維持 pending，之後仍可 `set_result` |
| ③ 外層 Task 被取消 | 轉發取消給 `fut` | 殼被取消，`fut` 一樣不受影響 |
| ① `fut` 先完成 | 正常回傳 | 殼跟著完成並轉發結果（沒有差別） |

一句話：**`wait_for` 負責「限時盯著」，逾時時預設會連 `fut` 一起取消；`shield` 讓它只取消「盯著的那層殼」，原本的 `fut` 還活著。** 這就是心跳迴圈能成立的原因：每一圈逾時只是「醒來報平安」（丟 `TimeoutError`，轉成 `waiting` 推給前端保活），`fut` 本身毫髮無傷，直到有人 `set_result`。

### 陷阱
* **取消是預設的副作用**：`wait_for` 假設「逾時＝放棄這件工作」，所以會把取消打下去。
* **收尾可能拉長實際耗時**：內層 `finally` 若有耗時清理，`wait_for` 仍要等它收尾才會拋出 `TimeoutError`（各 Python 版本細節略有差異）。
* **完成與逾時撞車**：計時器觸發的同一個 tick，`aw` 剛好完成，結果可能被丟掉或轉成例外，邊界要測。

---

## 2. `asyncio.shield(arg)`：取消防火牆

### 職責
在 `arg`（Future 或 Task）外包一層**外殼**，讓從外面來的 `cancel()` **停在殼上，不往下傳給 `arg`**。

### 流程
1. 建立外層 Future `outer`，並替內層 `arg` 掛上回呼。
2. 正常情況：`arg` 完成 → `outer` 跟著完成並轉發結果／例外。
3. 有人對 `outer` 呼叫 `cancel()`（例如 `wait_for` 逾時）：
   * `outer` 變成 `cancelled`，這次**等待**中止。
   * **`arg` 不會被取消**，維持原狀（`pending` 或已完成），之後仍可被 `set_result()` / `set_exception()`。

### 陷阱
* **殼不是複製體**：底層仍是同一個 `arg`；之後 `arg.set_result(x)`，任何持有 `arg` 的地方都看得到。
* **責任轉移**：擋掉取消的同時，「`arg` 之後要怎麼收尾」變成**呼叫端的責任**；若沒人再等它、也沒人完成它，它會一直懸著。
* **`Task exception was never retrieved`**：`arg` 最後以例外結束，但外殼早已被取消、沒人觀察到該例外，回收時會印警告。
* **擋不住「自己這個 Task」被取消**：`shield` 只保護 `arg`；若執行 `await wait_for(shield(...))` 的外層 Task 本身被取消，等待仍會中止（`CancelledError` 照樣傳出）。

---

## 3. 實測：有沒有 `shield` 的差別

在 Python 3.14 實跑的結果（`f` 是一個 Future，0.1 秒逾時）：

| 情境 | 結果 |
|---|---|
| A：`await wait_for(f, 0.1)` | 逾時後 `f.cancelled() == True`；之後 `f.set_result(...)` → **`InvalidStateError`** |
| B：`await wait_for(shield(f), 0.1)` | 逾時後 `f.cancelled() == False`、仍 pending；之後 `f.set_result(True)` 成功 |
| C：`while` + `wait_for(shield(h), 0.1)`，0.35 秒後別處 `set_result` | 醒來 3 次（心跳），第 4 圈拿到結果 |
| D：對 Task 用 `wait_for(shield(t), 0.1)` | 逾時時 `t.done() == False`；之後 `await t` 仍得到結果 |

**A 就是不加 `shield` 的後果**：逾時順手把 Future 取消了，之後真正要送結果的人（例如使用者按下確認的 API）一呼叫 `set_result` 就爆 `InvalidStateError`。

可自己重現：

```python
import asyncio

async def main():
    loop = asyncio.get_running_loop()
    f = loop.create_future()
    try:
        await asyncio.wait_for(asyncio.shield(f), 0.1)   # 拿掉 shield 試試
    except asyncio.TimeoutError:
        print("cancelled?", f.cancelled())   # 有 shield: False；沒有: True
    f.set_result(True)                        # 沒有 shield 這行會 InvalidStateError

asyncio.run(main())
```

---

## 4. 疊加：`wait_for(shield(fut), T)` 的完整互動

```text
呼叫端 await wait_for(shield(fut), T)
   │
   ▼
[wait_for 計時器] ──(T 秒內 fut 完成)──▶ 取得結果，正常返回
   │
   └──(T 秒到，仍未完成)
          │
          ▼
     對 shield 的 outer 呼叫 cancel()
          ├──▶ outer 變 cancelled → wait_for 拋出 TimeoutError
          └──▶ fut 被 shield 擋住：不被取消，維持 pending
```

### 為什麼常搭配 `while` 迴圈？

單次 `wait_for(shield(fut), interval)` 只負責「這一小段等不到就先醒來報個平安」。外層 `while` 管**總期限**：

```python
deadline = loop.time() + TOTAL_TIMEOUT
result = None
while result is None and (remaining := deadline - loop.time()) > 0:
    try:
        result = await asyncio.wait_for(asyncio.shield(fut), min(INTERVAL, remaining))
    except asyncio.TimeoutError:
        heartbeat()          # 例如對前端送一個心跳
```

結束條件：`fut` 有結果、總期限到、或整個流程被外部取消（要在 `finally` 清掉殘留狀態）。`min(INTERVAL, remaining)` 避免最後一圈睡超過總期限。

---

## 5. 選型速查

| 需求 | 做法 | 原因 |
|---|---|---|
| 單次任務超時就放棄 | `wait_for(coro, timeout)` | 預設取消能避免殭屍任務 |
| 定期心跳／進度回報，但底層 Future 不能作廢 | `while` + `wait_for(shield(fut), interval)` | 保留 `fut` 狀態，之後仍能被喚醒 |
| 同上，但想少一層包裝 | `asyncio.Event` + 外部狀態 | `await event.wait()` 被取消時不會「作廢」事件本身，不需要 `shield` |
| 只是排隊互斥 | `asyncio.Lock` / `Semaphore` | `wait_for` 不是鎖，別把逾時當鎖語意 |
| 新程式碼想要逾時範圍 | `async with asyncio.timeout(T):`（3.11+） | 對整段區塊設限，逾時時取消的是**這個區塊的 Task**，語意與 `wait_for` 不同，別混用 |

## 相關筆記

* 實際應用（等人確認 + 心跳 + 放鎖）：[human_in_the_loop_tool_confirmation](../../01_LLM_Engineering/03_Agents_Workflows/human_in_the_loop_tool_confirmation.md)
* 另一種並發模型對照：[go_concurrency_goroutines](go_concurrency_goroutines.md)
