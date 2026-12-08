---
name: "sync-docs"
description: "Find the documents a change makes stale and update them (Diff Default: uncommitted changes, or the whole branch when it has commits ahead of its base). Use this skill before committing or opening a PR, after renaming or removing a file, command, option, setting or environment variable, or when the user asks whether the docs still match the code — e.g. 'ドキュメントの更新漏れを確認して', 'docs を同期して', 'README の手順まだ合ってる？', 'sync the docs'."
argument-hint: "[Base Branch]"
---

今の変更で古くなった（stale な）ドキュメントを探し、更新してください。
対象は今の変更に関係するドキュメントだけです。

# 差分の範囲を決める

ベースブランチは引数で受け取り、未指定なら `open-pr` スキルと同じく reflog から求める。
その上で、未コミットの変更とベースより進んだコミットの有無を確かめる。`@{upstream}` は push 前のブランチに無く、進んだコミットを見落とすため使わない。

```bash
git status --short; git log --oneline BASE_BRANCH..HEAD | head
```

- コミット前: 未コミットの変更（ステージ済み・未ステージの両方）を対象にする
- ブランチにベースより進んだコミットがある（PR 前）: `git diff BASE_BRANCH...HEAD` と未コミットの変更を合わせて対象にする

変更・追加・削除・リネームしたファイルの一覧と、差分の中身を把握したら次へ進む。

# 対象のドキュメントが実在するか確かめる

次のファイルとディレクトリが実在するかを `Glob` で確かめる。以降の手順で「対象のドキュメント」と呼ぶのは、ここで実在したものだけ。

- `**/README.md`
- `docs/`（`docs/adr/` を含む）
- `CONTEXT.md`・`CLAUDE.md`・`AGENTS.md`・`CONTRIBUTING.md`
- `**/.env.example`・`**/.env.template`

無いものは更新対象外とし、新しく作ることもしない。このスキルの役目は今あるドキュメントを変更に追いつかせることで、ドキュメントを足すかどうかは別の判断になるため。

# 候補のドキュメントを集める

次の 3 つの経路で候補を集め、どの経路で挙がったかを候補ごとに控える。

1. **フロントマター**: `Grep` で `^sources:` を持つ Markdown を探す。見つかったら、変更したファイルが `sources` の glob に当てはまるドキュメントを候補にする。glob は `Glob` で展開して照合する
2. **文言**: 差分で消えた・変わった識別子（関数名・コマンド・オプション・設定キー・環境変数・パス）と表示文言を、対象のドキュメントから `Grep` する。古い文言が残っているドキュメントを候補にする
3. **決まった連動先**（対象のドキュメントにあるものだけ）:
   - CLI の引数・設定キー・ファイルの配置・セットアップ手順を変えた: 変更したファイルのあるディレクトリから上へ辿って最も近い `README.md`
   - 開発環境の作り方、テスト・lint・ビルドのコマンドを変えた: `CONTRIBUTING.md`
   - 環境変数を足した・消した・リネームした: `.env.example` / `.env.template`
   - 新しい用語・呼び方を入れた: `CONTEXT.md`
   - やり直しのコストが大きい技術判断をした: `docs/adr/`
   - skills・rules・hooks・agents を足した・消した・リネームした: それを一覧にしている README

# 候補ごとに読み比べる

候補の該当箇所と差分を読み比べ、挙動・手順・配置・用語の説明が古くなっていないかを判断する。
実装の手段だけが変わり、説明が変わらないなら更新不要。
すべての候補に「更新する」か「更新不要（理由）」の判定がついたら次へ進む。

# フロントマターを直す

`sources` を使うプロジェクトで、ファイルの追加・削除・リネームがあったときだけ行う。

- 削除・リネームしたファイルの古いパスが、どこかの `sources` に残っていないか
- 追加したファイルを説明しているドキュメントがあれば、その `sources` に足したか
- 追加したドキュメントにフロントマターがあるか

# 更新する

機械的な修正はそのまま行う: 古いパス・名前の置き換え、リンク切れ、一覧の過不足。
説明をどう書き換えるかが設計判断になるもの（何を削り何を足すか、仕様をどう表現するか）は、`AskUserQuestion` で 1 つずつユーザーに確認してから直す。まとめて聞くと一部の論点にしか答えが返らず、残りが黙って決まりやすいため。
プロジェクトに一覧やリンクの検査スクリプトがあれば、更新後に実行する。

# 結果を伝える

次の 2 つを伝える。PR を作るときは、この内容を PR 本文に使う。

- 更新したドキュメントと、何を直したか
- 見直したが更新不要としたドキュメント。読み比べた箇所と理由を 1 行ずつ添える
