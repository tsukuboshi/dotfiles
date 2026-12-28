---
name: "summarize-activity"
description: "Summarize a week of ActivityWatch data — active time per day, top apps, window titles, web domains and categories — as tables (Week Default: the current Monday-start week; YYYYMMDD picks the week containing that day). Use this skill when the user asks where their time went or how much they worked — e.g. '今週の作業時間を集計して', '先週何に時間を使った？', 'ActivityWatch のデータをまとめて'."
argument-hint: "[YYYYMMDD]"
---

# ActivityWatch の 1 週間を集計する

この Mac の ActivityWatch に記録された 1 週間分の操作時間を、スクリプトで JSON に集計し、表にして返します。
操作時間は、ウィンドウの記録から離席（AFK）の時間を除いたものです。
日の区切りは ActivityWatch の設定 `startOfDay`（Settings → Start of day）に従い、週は月曜に始まります。

# 1. 集計する

引数に `YYYYMMDD` があればその日を含む週を、無ければ今週を集計します。
次のコマンドを、書かれたとおりの形で単独のコマンドとして実行します。

```bash
bash ~/.claude/skills/summarize-activity/scripts/fetch_activity.sh [YYYYMMDD]
```

サンドボックスは localhost への接続を禁じており、`genai/settings.json` の `sandbox.excludedCommands` はこの形のコマンドだけをサンドボックスの外で実行します。
`cd`、パイプ、リダイレクト、変数の前置き、`&&` や `;` での連結を付けると、サンドボックスの中で実行されて接続に失敗します。
同じディレクトリの `summarize_activity.sh` は `fetch_activity.sh` が呼ぶ集計部分なので、直接は実行しません。

終了コードが 2 のときは、引数の日付を実在する `YYYYMMDD` に直して実行し直します。
それ以外で 0 でないときは、標準エラーのメッセージをそのままユーザーに伝えて終えます。

**完了条件**: 終了コード 0 で JSON が出力されている。

# 2. 表にする

出力の JSON は次のキーを持ちます。秒数は整数です。

| キー | 内容 |
| --- | --- |
| `period` | 集計した期間の `start` と `end`（オフセット付きの ISO 8601） |
| `start_of_day` | 日の区切り（`HH:MM`） |
| `total_seconds` | 週の操作時間の合計 |
| `days` | 日ごとの `date` と `seconds`（月曜から日曜の 7 件） |
| `apps` | アプリごとの `app` と `seconds`（上位 10 件） |
| `titles` | ウィンドウタイトルごとの `app`・`title`・`seconds`（上位 10 件） |
| `domains` | ドメインごとの `domain` と `seconds`（上位 10 件）。macOS のウィンドウの記録がブラウザ（Chrome、Safari、Arc、Brave など）の前面タブの URL を持つときに集計する。数えるのは `http`・`https` の URL だけで（`chrome://newtab/` や `file://` は除く）、そうした URL が 1 件も無いと `null` |
| `categories` | カテゴリごとの `category`（階層は `>` 区切り）・`seconds`・`ratio`（合計に対する割合）。カテゴリが未作成だと `null` |

秒数は `12h 34m` の形に直し、次の順で返します。

1. 期間と、週の操作時間の合計
2. 日ごとの表（日付・曜日・操作時間）
3. 上位のアプリ、ドメイン、カテゴリの表。`Uncategorized` の割合が大きいときはその割合も書きます
4. 目立つ点を 2〜3 行（操作時間が偏った日、1 つのアプリやタイトルへの集中、`Uncategorized` の多さなど）

`categories` が `null` のときは、ActivityWatch の画面（`http://localhost:5600` → Settings → Categories）でカテゴリを作れば集計に加わることを 1 行で伝えます。
`domains` が `null` のときは、ドメインの表を省き、その週はブラウザの URL が記録されていないことを 1 行で伝えます。

**完了条件**: 1〜4 がそろい、表の時間が JSON の秒数と一致している。
