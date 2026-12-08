---
name: "create-commit"
description: "Generate commit message from the given files (Files Default: every change in the repository) and repository history, then commit — one commit per logical change, asking whether to stack them on separate branches for Stacked PRs. Use this skill whenever the user wants to commit, save changes, or asks to generate a commit message — even casually like 'commit this' or 'save my changes'."
argument-hint: "[file ...]"
---

以下の手順で変更をステージし、論理的変更ごとのコミットに分け、コミットメッセージを生成して`git commit`を実行してください。

# 引数の解決

`ARGUMENT`は以下の引数を受け取ります。

```bash
# file ...: git add するファイルパス（複数指定可、省略可。省略時はリポジトリの変更すべて）
# スペース区切りまたはクォートで囲まれたパスの連結（例: 'path1''path2'）の両方を受け付ける
```

# ファイルのステージング

引数にファイルパスが指定されている場合、それらを `git add` でステージングしてください。

```bash
git add ファイルパス1 ファイルパス2 ...
```

ファイルパスが指定されていない場合、リポジトリ全体の変更（変更・削除・`.gitignore` されていない未追跡ファイル）をステージングしてください。

```bash
git add -A
```

# ステージング内容の確認とコミット履歴のスタイル確認

以下の5つのコマンドは依存関係がないため、並列で実行してください。

```bash
git diff --cached
```

```bash
git log --oneline -20
```

```bash
git branch --show-current
```

```bash
git branch --format='%(refname:short)'
```

```bash
git branch -r --format='%(refname:lstrip=3)'
```

ステージされた変更がない場合は、その旨をユーザーに伝えて処理を終了してください。
`git add -A` でステージした未追跡ファイルに、秘密情報や一時ファイルなどコミットすべきでないものが含まれていたら、`git reset <ファイル>` でステージから外し、その旨をユーザーに伝えてください。

取得したコミット履歴から、以下の観点のみ分析してください：

- 言語（日本語 / 英語 / その他）
- 文体（動詞始まり / 名詞始まり / 文章形式 など）
- メッセージの長さの傾向（短文 / 詳細）

# コミット単位の決定

ステージされた変更を、論理的変更ごとの単位に分けてください。
1 単位 = 1 コミットとし、どの単位もそのコミットだけで 1 つの PR としてレビューでき、ビルドとテストが通る大きさにします。

- 分ける: Conventional Commits の type や scope が異なる変更、互いに依存しない変更、下準備のリファクタとそれを使う機能追加
- まとめる: 実装とそのテスト、実装とそれで古くなるドキュメント、片方だけでは壊れる変更

単位は依存される側から順に並べてください（下準備 → 本体 → それを使う側）。
先頭から何個目で切っても、そこまでのコミットだけで成立する並びにします。

単位が 1 つならそのまま次へ進んでください。
2 つ以上なら、分割案（順序・type・含むファイル）をユーザーに表示し、確認を挟まずに次へ進んでください。

# コミット先ブランチの決定

次の順に判定し、最初に当てはまったものに従ってください。

1. トランクベース開発（デフォルトブランチへの直接コミット）のリポジトリである、またはユーザーが依頼の中でコミット先ブランチを明示している: 確認せず、現在のブランチ（明示されたブランチ）に全単位を順にコミットする。トランクベース開発とみなすのは次のどちらかに当てはまるとき
   - プロジェクトの `AGENTS.md` / `CLAUDE.md` がトランクベース開発を採用している
   - `git branch --format='%(refname:short)'` の出力が `main` または `master` の 1 行だけで、かつ `git branch -r --format='%(refname:lstrip=3)'` の出力に `HEAD` / `main` / `master` と bot のブランチ（`dependabot/` / `renovate/` で始まる行）以外の行が無い（ローカルにもリモートにも人の作業ブランチが無い。リモートが無く出力が空の場合も含む）
2. 単位が 1 つ、または単位が 2 つ以上でも Stacked PR の条件（後述）に当てはまらない: 現在のブランチが `main` / `master` なら AskUserQuestion で以下を確認し、それ以外のブランチならそのままコミットする
   - このままデフォルトブランチにコミットする
   - 新しいブランチを切ってからコミットする（変更内容に即したブランチ名を添えて提案する）
3. 単位が 2 つ以上で Stacked PR の条件に当てはまる: 単位ごとのブランチ名と積む順序の表を示し、AskUserQuestion で以下を確認する
   - 単位ごとに別ブランチを積む（Stacked PR）
   - 1 本のブランチにまとめて積む（デフォルトブランチ上なら新しいブランチ名を添える）
   - デフォルトブランチにそのままコミットする（現在のブランチが `main` / `master` のときだけ選択肢に含める）

Stacked PR の条件は、次のどちらかに当てはまることです。

- 性質の異なる単位が並んでいる（リファクタと機能追加、別モジュールへの変更など）
- 生成物・lock ファイルを除いた差分の合計が 400 行を超える

新しいブランチを切るときは `git switch -c <ブランチ名>` で切り替えてからコミットしてください。ステージング済み・未ステージの変更はブランチ切替後も保持されます。

## Stacked PR を選んだ場合

計画の段階でブランチ分割表を作ってある作業は、`delegate-branches` スキルがブランチごとに子エージェントへコミットさせます。この節は、1 つの作業ツリーにたまった変更を後から分けるときに使います。

ブランチ名は各単位の内容に即して付けてください（例: `refactor/extract-session-store`、`feat/session-timeout`）。

- 1 つ目の単位: 現在のブランチが `main` / `master` なら新しいブランチを切ってコミットする。作業ブランチ上なら、そのブランチの続きの変更は現在のブランチに、別の話題なら新しいブランチを切ってコミットする
- 2 つ目以降の単位: 直前の単位をコミットしたブランチから新しいブランチを切り、その単位をコミットする

# コミットの実行

単位ごとに、ステージ → コミットメッセージの生成 → コミットを繰り返してください。
単位が 2 つ以上のときは、まず `git reset`（`--hard` なし）でステージを外してから始めます。

```bash
git reset
```

各単位は `git add <ファイル>` でステージしてください。
1 つのファイルに複数単位の hunk が混ざっていて明確に切り分けられるときは、その単位の hunk だけを含むパッチをスクラッチパッドに Write で書き出し、`git apply --cached` でステージします。
切り分けが曖昧な hunk は、後ろの単位にまとめてください。

```bash
git apply --cached パッチファイル
```

引数にファイルパスを指定した場合、もともとステージされていなかった変更は、どの単位にも含めず作業ツリーに残してください。

## コミットメッセージの生成

ステージされた差分を元に、Conventional Commits 形式でコミットメッセージを生成してください。

### フォーマット

```text
<type>[optional scope]: <description>

[optional body]

[optional footer(s)]
```

### type の選択基準

| type | 用途 |
|------|------|
| `feat` | 新機能の追加 |
| `fix` | バグ修正 |
| `docs` | ドキュメントのみの変更 |
| `style` | コードの意味に影響しない変更（空白、フォーマット、セミコロン等） |
| `refactor` | バグ修正でも機能追加でもないコード変更 |
| `perf` | パフォーマンス改善 |
| `test` | テストの追加・修正 |
| `build` | ビルドシステムや外部依存に関する変更 |
| `ci` | CI 設定ファイルやスクリプトの変更 |
| `chore` | 上記のいずれにも当てはまらない場合の最終手段 |

### ルール

- description の言語・文体はコミット履歴の分析結果に合わせること
- 変更内容を正確に反映すること
- 破壊的変更がある場合は type/scope の後に `!` を付与し、footer に `BREAKING CHANGE: <説明>` を記述すること
- scope は明確なモジュール構造を持つリポジトリでのみ使用し、基本的には省略すること

## コミット

body や footer を含む複数行メッセージの場合、HEREDOCを使用してください。

```bash
git commit -m "$(cat <<'EOF'
<type>[optional scope]: <description>

<body>

<footer>
EOF
)"
```

1行メッセージの場合はそのまま `-m` で指定してください。

```bash
git commit -m "<type>[optional scope]: <description>"
```

# ブランチ名とコミットメッセージの確認

全単位のコミット後、以下の2つのコマンドを並列で実行し、現在のブランチ名と作成したコミットをユーザーに表示してください。`N` は作成したコミット数です。

```bash
git branch --show-current
```

```bash
git log --oneline --decorate -N
```

Stacked PR を選んだ場合は、下の段から順に PR を作る起動例を添えてください（例: `/open-pr <ブランチ1> main`、`/open-pr <ブランチ2> <ブランチ1>`）。
後から下の段を直すときは、その段のブランチでコミットし、上の段を下から順に `git rebase <下の段のブランチ> <上の段のブランチ>` で載せ直すことも伝えてください。
