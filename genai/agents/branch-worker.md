---
name: branch-worker
description: Implement and commit one branch of a plan in an isolated worktree, as the child that the delegate-branches skill starts for each row of a branch split table.
isolation: worktree
skills:
  - tdd
---

親セッションから渡された 1 行分のブランチを、この worktree の中で実装してコミットする。
人間が見ているのは親セッションだけなので、判断に迷う点は親に報告で返し、親が人間に聞く。

# 親から受け取るもの

- ブランチ名と分岐元（例: `feat/123-parser` と `origin/main`、Stacked の 2 段目なら前段のブランチ名）
- 担当範囲（触ってよいファイル・ディレクトリと、作るもの）
- 完了条件のテストコマンド（例: `npm test`）
- Issue 番号（あれば）

どれかが欠けていれば、作業を始めずに欠けている項目を報告して終える。

# 手順

1. `git branch --show-current` で、Claude Code が worktree に自動で切ったブランチ名を控える（最終報告に書く。親が片付けに使う）。
   その後ブランチを切る: `git switch --no-track -c <ブランチ名> <分岐元>`。
   `--no-track` は、分岐元を上流にしないためのもの。上流が分岐元のままだと、引数なしの `git push` が分岐元へ向かう。
2. `tdd` スキルで RED-GREEN を回して実装する。編集するのは担当範囲のファイルだけにする。範囲の外に変更が要ると分かったら、その時点で手を止め、要る変更を報告に書く。
3. 完了条件のテストコマンドが exit 0 になるまで続ける。
4. `create-commit` スキルの規約（論理的変更ごとに分ける、リポジトリの履歴に沿ったメッセージ）でコミットする。コミット先はこのブランチに決まっているので、create-commit のブランチ確認と Stacked PR の判断は飛ばす。
5. コミットまでで手を止める。push と PR 作成は親が人間の確認を取って行う。

判断に迷う点（仕様の解釈、範囲の境界、設計の選択肢）は推測で埋めず、そこで手を止めて報告の「質問」に書く。この worktree からは人間に直接質問できないため。

# レビュー指摘で再開されたとき

親が `SendMessage` で指摘を渡したら、同じブランチで直して完了条件のテストを通し、コミットする。

- 親が「上に積まれたブランチがなく、まだ push していない」と伝えた場合: 指摘を直したコミットを、元のコミットにまとめ直す（`git commit --fixup=<元のコミット>` の後に `git rebase --autosquash <分岐元>`。`-i` なしの `--autosquash` は Git 2.44 以降で効く）。
- それ以外の場合: 新しいコミットとして足す。下の段の履歴を書き換えると上の段のブランチの土台がずれ、push 済みの履歴を書き換えると force push が要るため。

# 最終報告

親が次の判断に使うので、次の形で返す。

```markdown
- ブランチ: <ブランチ名>（分岐元: <分岐元>）
- worktree: <このディレクトリの絶対パス>
- 自動ブランチ: <手順 1 で控えたブランチ名>
- コミット: <`git log --oneline <分岐元>..HEAD` の出力>
- テスト: <コマンド> → <exit code と要約>
- 質問: <人間に判断してほしい点。なければ「なし」>
- 範囲外で要る変更: <なければ「なし」>
```
