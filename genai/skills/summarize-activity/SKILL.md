---
name: "summarize-activity"
description: "Summarize a period of ActivityWatch data — active time per day, top apps, window titles, web domains and categories — as tables (Period Default: the 7 days ending today; one YYYYMMDD gives the 7 days ending that day, two give the days from the first through the second). Use this skill when the user asks where their time went or how much they worked — e.g. '今週の作業時間を集計して', '先週何に時間を使った？', 'ActivityWatch のデータをまとめて'."
argument-hint: "[YYYYMMDD [YYYYMMDD]]"
---

# ActivityWatch の記録を期間で集計する

この Mac の ActivityWatch に記録された期間の操作時間を、スクリプトで JSON に集計し、表にして返します。
操作時間は、ウィンドウの記録から離席（AFK）の時間を除いたものです。
日の区切りは ActivityWatch の設定 `startOfDay`（Settings → Start of day）に従います。

# 1. 集計する

期間は引数の日付の数で決まります。

| 引数 | 期間 |
| --- | --- |
| なし | 今日を含めて遡る 7 日間 |
| `YYYYMMDD` | その日を含めて遡る 7 日間 |
| `YYYYMMDD YYYYMMDD` | 1 つ目の日から 2 つ目の日まで（両端を含み、366 日まで） |

ユーザーが「先週」「12 月」のように言葉で期間を指定したときは、開始日と終了日の 2 つの日付に直して渡します。
次のコマンドを、書かれたとおりの形で単独のコマンドとして実行します。

```bash
bash ~/.claude/skills/summarize-activity/scripts/fetch_activity.sh [YYYYMMDD [YYYYMMDD]]
```

サンドボックスは localhost への接続を禁じており、`genai/settings.json` の `sandbox.excludedCommands` はこの形のコマンドだけをサンドボックスの外で実行します。
`cd`、パイプ、リダイレクト、変数の前置き、`&&` や `;` での連結を付けると、サンドボックスの中で実行されて接続に失敗します。
同じディレクトリの `summarize_activity.sh` は `fetch_activity.sh` が呼ぶ集計部分なので、直接は実行しません。

終了コードが 2 のときは、引数を直して実行し直します。日付は実在する `YYYYMMDD` で 2 つまで、開始日は終了日以前、期間は 366 日までです。
それ以外で 0 でないときは、標準エラーのメッセージをそのままユーザーに伝えて終えます。

**完了条件**: 終了コード 0 で JSON が出力されている。

# 2. 表にする

出力の JSON は次のキーを持ちます。秒数は整数です。

| キー | 内容 |
| --- | --- |
| `period` | 集計した期間の `start` と `end`（オフセット付きの ISO 8601） |
| `start_of_day` | 日の区切り（`HH:MM`） |
| `total_seconds` | 期間の操作時間の合計 |
| `days` | 日ごとの `date` と `seconds`（期間の 1 日に 1 件） |
| `apps` | アプリごとの `app` と `seconds`（上位 10 件） |
| `titles` | ウィンドウタイトルごとの `app`・`title`・`seconds`（上位 10 件） |
| `domains` | ドメインごとの `domain` と `seconds`（上位 10 件）。macOS のウィンドウの記録がブラウザ（Chrome、Safari、Arc、Brave など）の前面タブの URL を持つときに集計する。数えるのは `http`・`https` の URL だけで（`chrome://newtab/` や `file://` は除く）、そうした URL が 1 件も無いと `null` |
| `categories` | カテゴリごとの `category`（階層は `>` 区切り）・`seconds`・`ratio`（合計に対する割合）。カテゴリが未作成だと `null` |

秒数は `12h 34m` の形に直し、次の順で返します。

1. 期間と、その操作時間の合計
2. 日ごとの表（日付・曜日・操作時間）
3. 上位のアプリ、ドメイン、カテゴリの表。`Uncategorized` の割合が大きいときはその割合も書きます
4. 目立つ点を 2〜3 行（操作時間が偏った日、1 つのアプリやタイトルへの集中、`Uncategorized` の多さなど）

`categories` が `null` のときは、ActivityWatch の画面（`http://localhost:5600` → Settings → Categories）でカテゴリを作れば集計に加わることを 1 行で伝えます。
`domains` が `null` のときは、ドメインの表を省き、その期間はブラウザの URL が記録されていないことを 1 行で伝えます。

**完了条件**: 1〜4 がそろい、表の時間が JSON の秒数と一致している。
