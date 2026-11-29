---
name: "merge-branch"
description: "Merge the latest base branch into the current working branch, then run the project's tests and lint (Base Default: main). Hands merge conflicts to resolving-merge-conflicts. Use this skill when the user wants to bring the base branch into their branch or check that it still passes after doing so — e.g. 'main をマージして', '最新の main を取り込んで', 'main の内容をマージして ruff が通るか確認して', 'update branch with main'."
argument-hint: "[Base Branch]"
---

以下の手順で最新の base ブランチを作業ブランチにマージし、テストや lint で確かめてください。

# 引数の解決

`ARGUMENT`は1つの引数を受け取ります。

- 第一引数: Base Branch名（未指定時は`main`）

引数が`origin/`で始まる場合は、先頭の`origin/`を取り除いた残りを`BASE_BRANCH`とします（マージの対象は常に`origin/BASE_BRANCH`のため）。

```bash
git check-ref-format --branch BASE_BRANCH
```

このコマンドが失敗した場合、または`BASE_BRANCH`が`-`か`+`で始まる場合は、ブランチ名を確かめて依頼し直すよう伝えて終了してください（オプションや refspec として解釈されるのを防ぐため）。

依頼文に検査の指定（例: 「ruff が通るか確認して」）があれば、それを`CHECKS`として控えてください。

以降の手順では`BASE_BRANCH`を解決した値に置き換えて実行してください。

# 前提の確認

以下の2つのコマンドは依存関係がないため、並列で実行してください。

```bash
git branch --show-current
```

```bash
git status --porcelain
```

`git branch --show-current`の出力が空なら detached HEAD です。ブランチに切り替えてから依頼するよう伝えて終了してください。
出力を`CURRENT_BRANCH`として控えてください。

`CURRENT_BRANCH`が`BASE_BRANCH`自身なら、作業ブランチに切り替えてから依頼するよう伝えて終了してください。

`git status --porcelain`の出力が空でなければ、未コミットの変更があります。
`AskUserQuestion`で「退避して続行」「中止」のどちらにするかを確認してください。
「中止」なら何もせずに終了してください。
「退避して続行」なら、退避は「stash による退避」で行います（fetch や取り込むコミットの確認が失敗したときに変更を退避したまま終わらないよう、マージの直前まで遅らせるため）。

# base の最新化

```bash
git fetch origin --prune
```

fetch が失敗した場合は、エラーを伝えて終了してください（まだ何も退避していないため、作業ツリーはそのまま残ります）。

マージの対象は常に`origin/BASE_BRANCH`です。ローカルの`BASE_BRANCH`は、手元で古いまま残りやすいため、次の条件を満たすときだけ併せて最新化します。

```bash
git for-each-ref --format='%(refname:short)%09%(worktreepath)' refs/heads/BASE_BRANCH
```

- 出力が無い（ローカルブランチが存在しない）: 何もしない
- 2列目が空（存在し、どの worktree でも開かれていない）: 以下で fast-forward する
- 2列目がパス（どこかの worktree で開かれている）: 何もしない（開かれているブランチへの fetch は Git が拒否するため）

```bash
git fetch origin BASE_BRANCH:BASE_BRANCH
```

このコマンドは fast-forward できるときだけ更新します。
失敗したらローカルの`BASE_BRANCH`が`origin/BASE_BRANCH`から分岐している旨を伝え、そのまま`origin/BASE_BRANCH`を取り込んで続行してください。

# 取り込むコミットの確認

```bash
git log --oneline HEAD..origin/BASE_BRANCH
```

`origin/BASE_BRANCH`が見つからずに失敗した場合は、リモートにそのブランチが無い旨を伝えて終了してください（まだ何も退避していません）。

取り込むコミットの一覧と件数をユーザーに表示してください。
0件なら作業ブランチは最新である旨を伝え、退避もマージもせずに「検査」へ進んでください（作業ツリーの変更を含めた現在の状態を検査します）。

# stash による退避

「前提の確認」で「退避して続行」を選んだ場合だけ実行してください。
未追跡ファイルも含めて退避します（未追跡ファイルが取り込むコミットのパスと重なってマージが止まるのを防ぐため）。
base が同じパスのファイルを追加していた場合は、「stash の復元」の pop で衝突として表に出ます。

```bash
git stash push -u -m "merge-branch: CURRENT_BRANCH"
```

```bash
git rev-parse 'stash@{0}'
```

出力を`STASH_SHA`として控えてください。
`git stash pop`は SHA を受け付けず`stash@{N}`の形式だけを受け付けるため、SHA は復元時に退避したエントリを特定するために使います（以降に別の stash が積まれても取り違えないため）。

# マージ

マージ前のコミットを控えてください。

```bash
git rev-parse HEAD
```

出力を`PRE_MERGE`として控え、マージします。

```bash
git merge --no-edit origin/BASE_BRANCH
```

コンフリクトしたら、コンフリクトしたファイルを伝えた上で、`AskUserQuestion`で「解消する」「中止する」のどちらにするかを確認してください。

「中止する」なら、マージ前の状態に戻して「stash の復元」へ進んでください（検査はしません）。

```bash
git merge --abort
```

「解消する」なら、`resolving-merge-conflicts`スキルを起動してください。
その際、手順1〜3（状況の把握、各コンフリクトの意図の確認と解消、解消したファイルの`git add`）だけを行い、検査の実行・他のコードの修正・コミットはしないよう明示して依頼してください（検査はこのスキルの「検査」で行い、修正は検査の結果を見せてから確認するため）。

スキルから戻ったら、マージがまだ進行中かを確かめます。

```bash
git rev-parse -q --verify MERGE_HEAD
```

出力があればマージは進行中のため、以下でマージコミットを作ってください。

```bash
git commit --no-edit
```

出力が無ければ、マージコミットは既に作られている旨を伝えてそのまま進んでください。

# 検査

`CHECKS`があればそれを実行してください。
無ければ次の順に探し、最初に見つかった層の検査をすべて実行してください。

1. `AGENTS.md` / `CLAUDE.md`に書かれた検査・テストのコマンド
2. `package.json`の`test` / `lint` / `typecheck` script（パッケージマネージャはロックファイルで判定する）
3. `Makefile`の`test` / `lint` / `check`ターゲット
4. 言語ごとの設定: `pyproject.toml`（ruff / pytest / mypy の設定があるもの）、`Cargo.toml`（`cargo test` / `cargo clippy`）、`go.mod`（`go test ./...` / `go vet ./...`）

マージした場合は、自動で探した検査を実行する前に、マージで変わったファイルを確かめてください。

```bash
git diff --name-only PRE_MERGE HEAD
```

上記の検査を定義するファイル（`AGENTS.md`、`CLAUDE.md`、`package.json`、`Makefile`、`pyproject.toml`、`Cargo.toml`、`go.mod`、ロックファイル）が含まれていれば、これから実行するコマンドはマージで取り込んだ内容に由来する旨を、該当ファイルと実行するコマンドを添えて伝えてから実行してください。
伝えるだけで、実行は止めません。

どれも見つからなければ、検査をスキップした旨を伝えてください。

検査はマージ直後、stash を復元する前に実行します（退避した作業中の変更が検査結果に混ざらないため）。

検査が失敗したら、マージした場合は以下でマージが持ち込んだ変更と照らし、失敗の原因がマージで入った変更か元からあったものかを分かる範囲で切り分けてください。
`PRE_MERGE`との差分のため、fast-forward でマージした場合にも使えます。

```bash
git diff --stat PRE_MERGE HEAD
```

修正には手を付けず、切り分けの結果を添えて、修正するかを`AskUserQuestion`で確認してください。

# stash の復元

「stash による退避」で退避した場合だけ実行してください。
退避したエントリを`STASH_SHA`で探します。

```bash
git stash list --format='%gd %H %gs'
```

2列目が`STASH_SHA`の行の1列目（`stash@{N}`）を`STASH_REF`として控えてください。3列目が`merge-branch: CURRENT_BRANCH`であることも確かめてください。
該当する行が無ければ、退避したエントリが見つからない旨と`STASH_SHA`を伝えて終了してください。

```bash
git stash pop STASH_REF
```

pop が失敗した場合（コンフリクトした、または`already exists, no checkout`や`could not restore untracked files from stash`で未追跡ファイルを戻せなかった）、stash は消えずに残ります。
その場合はそれ以上の操作をせずに止まり、失敗の理由と、stash を`STASH_REF`として残している旨を伝え、以下で退避した内容を表示してください。

```bash
git stash show --include-untracked --stat STASH_REF
```

# 結果の表示

以下をまとめて伝えてください。

- 取り込んだコミットの件数と、マージの方法（マージコミット / fast-forward / 取り込みなし / 中止）
- コンフリクトの有無と、解消したファイル
- マージで変わった検査の定義ファイル（あれば）
- 検査ごとのコマンドと成否
- stash の退避・復元の結果（stash を残した場合は`STASH_REF`と`STASH_SHA`）

push は行わず、リモートに反映する場合は`git push`を提案してください。
