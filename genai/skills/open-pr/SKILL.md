---
name: "open-pr"
description: "Create PR via GitHub Web UI without gh CLI (Compare Default: current branch, Base Default: reflog origin). Use this skill whenever the user wants to create a pull request, open a PR, or submit changes for review. This skill intentionally avoids gh CLI because its OAuth token requires broader permissions than necessary — instead it opens the GitHub Web UI directly."
argument-hint: "[Compare Branch] [Base Branch]"
---

以下の手順で新しいPull Request(PR)をGitHub Web UI経由で作成してください。

# 引数の解決

`ARGUMENT`はスペース区切りで2つの引数を受け取ります。

- 第一引数: Compare Branch名（未指定時は現在のブランチ）
- 第二引数: Base Branch名（未指定時はreflogから自動検出）

第一引数が未指定の場合、以下のコマンドで現在のブランチ名を取得してください。

```bash
git branch --show-current
```

第二引数が未指定の場合、以下のコマンドでベースブランチを検出してください。

```bash
git reflog show COMPARE_BRANCH --format='%H' | tail -1
```

```bash
git branch --contains 上記で取得したハッシュ --merged COMPARE_BRANCH
```

出力から`COMPARE_BRANCH`自身を除いた最初のブランチ名を`BASE_BRANCH`としてください。
`--merged`で候補を`COMPARE_BRANCH`の祖先に絞るのは、Stacked PR で上に積んだブランチを base に選ばないためです。
`COMPARE_BRANCH`自身しか残らない場合（ブランチを切った後に base が進んだ場合など）は、`--merged COMPARE_BRANCH`を外して再実行してください。

`BASE_BRANCH`が空、またはローカル・リモートに存在しないブランチ名だった場合は、ユーザーにベースブランチを確認してから続行してください。

引数の解決後、`COMPARE_BRANCH`と`BASE_BRANCH`をユーザーに表示してください。

以降の手順では`${COMPARE_BRANCH}`と`${BASE_BRANCH}`を解決した値に置き換えて実行してください。

# リモートへのプッシュ確認

`COMPARE_BRANCH`がリモートにプッシュ済みかつ最新であることを、1 回のコマンドで確認してください。

```bash
git fetch origin COMPARE_BRANCH 2>/dev/null; echo "LOCAL=$(git rev-parse COMPARE_BRANCH)"; echo "REMOTE=$(git rev-parse --verify --quiet origin/COMPARE_BRANCH)"
```

- `REMOTE=` が空の場合（リモートブランチが存在しない）: `git push -u origin COMPARE_BRANCH` を実行して続行
- LOCAL ≠ REMOTE の場合: ローカルに未プッシュのコミットがある旨を伝え、`git push origin COMPARE_BRANCH` を実行して続行
- LOCAL = REMOTE の場合: そのまま続行

push のたびにユーザーの確認が出ます。
ユーザーが拒否したとき、または `git-push-guard.sh` が拒否したとき（force push が要る、`COMPARE_BRANCH` が既定ブランチ、など）は、必要なコマンドをユーザーに提示して中断してください。

# コミット履歴とベースブランチとの差分確認

以下の2つのコマンドは依存関係がないため、並列で実行してください。

```bash
git log --oneline BASE_BRANCH...COMPARE_BRANCH
```

```bash
git diff BASE_BRANCH...COMPARE_BRANCH
```

# PRテンプレートファイルの内容確認

以下の優先順でGlobで検索し、最初に見つかったファイルをReadで読み取ってください。ファイル名`pull_request_template`は大文字小文字不問。どちらにもない場合はスキップ。

1. `.github/pull_request_template*`
2. `${HOME}/dotfiles/.github/pull_request_template*`

# PRタイトルとボディの生成

コミット履歴、差分、PRテンプレートファイルの内容を元に、以下を生成してください。

## PRタイトル

変更内容の視点で書く。
「何をどう変更したか」を簡潔に表し、
Conventional Commits形式のプレフィックス（feat/fix/refactor等）を付ける。
create-commitスキルのtype選択基準に従うこと
（例: 「fix: セッション管理のタイムアウト処理を修正」「feat: ユーザー招待APIとUIを実装」）

## PRボディ

PRボディは「何をどう変えたか」「なぜその実装にしたか」「どう確認したか」を中心に書く。レビュアーが差分を読まなくても変更の輪郭と意図が掴めることがゴール。

### 必ず含める項目

- **概要**: 何を変更したかの1〜2行サマリ
- **実装方針**: 設計判断の理由や採用した方針（3〜5項目）
- **動作確認**: 確認手順 / テスト結果 / スクリーンショット参照（3〜6項目）
- **関連 Issue**: `Closes #N` / `Refs #N`（任意）

### Stacked PR の場合

`BASE_BRANCH`がデフォルトブランチ以外のときは、Stacked PR の上の段として扱います。

- 概要に、`BASE_BRANCH`の PR の上に積んでいる旨を書く
- 関連 Issue は `Refs #N` にし、`Closes #N` はスタック最上段の PR だけに書く（途中の段のマージで Issue が閉じないようにするため）

### PRテンプレートがある場合の扱い

PRテンプレートのセクション構成には従う。ただし以下のルールで運用する：

- 「必ず含める項目」（概要・実装方針・動作確認・関連 Issue）に相当するセクションは必ず埋める。テンプレートに該当セクションが無ければ、テンプレートに合わせた見出し名で追記してよい
- テンプレートの見出しは、コメントに「削除可」とあっても削除しない。スクリプトがテンプレートの見出しをすべて必須として検査するため。書くべき内容が無いセクション（例: 補足事項）には「なし」と書く
- いずれの場合も、各セクションは上記の粒度で要約する

### 含めないもの

GitHub の PR 作成エンドポイントは URL 全体で約 8KB が上限（超過すると `Whoa there! Your request URL is too long.` エラーになる）。日本語は URL エンコード後に 1 文字 = 9 バイトに膨らむため、本文は最初から簡潔に保つ。以下は PR 本文ではなく関連 Issue / コミットメッセージ / コード内コメント / リンク先ドキュメントに残す。

- コードブロックの長大な貼り付け（差分全文・ログ全文・スタックトレース全文など）
- コミットメッセージそのものの再掲（履歴から参照可能）
- 関数シグネチャやファイル単位の修正内容の詳細列挙

### 文字数の目安

- 日本語本文: **600文字以内**を目標
- 英語主体の本文: 2000文字以内を目標

生成後に本文が上記を超えていたら要約し直す。詳細が必要な情報は関連 Issue / コミットメッセージ / リンク先ドキュメントで参照させる。

# ラベルの選択

PRタイトルのConventional Commits typeと変更内容を基準に、以下からラベルを選んでください。通常は1つ、機能追加とドキュメント更新が主要な変更として並ぶ場合など、明確に複数該当するときのみ複数選びます。

| type | ラベル |
|---|---|
| `fix` | `bug` |
| `feat` | `enhancement` |
| `docs` | `documentation` |
| `build(deps)` / `chore(deps)` など依存関係の更新 | `dependencies` |
| 上記以外（`refactor` / `test` / `style` / `ci` など） | 省略する |

`bug` / `documentation` / `enhancement` はGitHubが全新規リポジトリに用意するデフォルトラベルのため、publicでもprivateでも利用できる。`dependencies` はDependabotが作成する慣例ラベルで、Dependabotを有効化したリポジトリに存在する。

リポジトリに存在しないラベルを指定した場合は、そのラベルが無視されるだけでPR作成自体は成功する。

選んだラベルは、後述のコマンドの `--labels` に渡してください。複数選んだ場合はカンマ区切りの1つの文字列にし、省略する場合は `--labels` ごと外します。

# PR作成ページをブラウザでオープン

まず、リポジトリURLを取得してください。

```bash
git remote get-url origin
```

取得したリモートURLからリポジトリURLを構成してください。

- SSH形式（`git@github.com:owner/repo.git`）: `git@github.com:` を `https://github.com/` に置換
- HTTPS形式（`https://github.com/owner/repo.git`）: そのまま使用

いずれの場合も末尾の `.git` は除去してください。

次に、PRボディをスクラッチパッドなどの一時ファイルに Write で書き出してください。

最後に、`open_form.sh` で PRボディを検査し、通ったときだけ PR 作成ページを開いてください。以下のコマンドは書かれたとおりの形で、単独のコマンドとして実行してください。`cd`、パイプ、リダイレクト、変数の前置き、`&&` や `;` での連結を付けると、ブラウザを開けずに失敗します。

```bash
bash ~/.claude/skills/open-pr/scripts/open_form.sh pr --repo-url REPO_URL --base BASE_BRANCH --compare COMPARE_BRANCH --title "PRタイトル" --body-file ボディのファイル --template テンプレートのパス --labels "選択したラベル"
```

- `--template`: 読み取った PR テンプレートのパス。テンプレートが無ければ外す。渡すと、テンプレートの見出しが 1 つでも本文に無ければ止まる

スクリプトは以下を検査し、1 つでも引っかかると exit 2 で指摘を出し、ページを開きません。
指摘に沿ってボディのファイルを Edit で直し、同じコマンドを再実行してください。
gitleaks・rumdl・typos のいずれかが入っていないと、その検査を飛ばして `warning:` を出します。そのときは、どの検査を飛ばしたかをユーザーに伝えてください。

- タイトルとボディに秘密情報が含まれていないか（gitleaks）
- ボディの Markdown の書式（rumdl）と、タイトル・ボディの typo（typos）
- テンプレートの `<!-- -->` コメントの消し残し、空のセクション、テンプレートの見出しの欠落（例外なし）
- 行頭の `# 478` のように数字だけの見出し（GitHub は Issue へのリンクではなく見出しとして表示する。`#478` と詰めて書く）
- URL が GitHub の上限（8000 バイト）を超えていないか

assignees は、GitHub ログイン名を保持する慣例的な git config キー `github.user`（`gh` CLI に依存しない）が設定済みならスクリプトが付けます。`user.name` は表示名（フルネーム等）が入っていて GitHub ログインと一致しないケースが多いため使いません。未設定なら assignees は省略されるので、PR 作成ページで手動アサインしてもらってください。

Stacked PR の上の段を開いたときは、最後に以下を伝えてください。

- 下の段から順にマージする。下の段のブランチをマージ後に削除すると、GitHub が上の段の PR の base を自動で付け替える
- squash merge したときは、上の段を `git rebase --onto <新しい base> <マージ前の下の段のブランチ> <上の段のブランチ>` で載せ直し、`git push --force-with-lease --force-if-includes` で更新する
