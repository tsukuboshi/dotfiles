---
name: "delegate-branches"
description: "Implement an approved plan by starting one branch-worker subagent per row of its branch split table, each in its own worktree, then review, push and open the PRs from this session. Use this skill in phase 3 of the plan-mode workflow, or when the user wants work split across several branches or Stacked PRs while they watch only this session — e.g. 'ブランチごとに子エージェントに実装させて', '分割表どおりに実装して'."
argument-hint: "[plan file]"
---

承認済みプランのブランチ分割表を、1 行につき 1 つの `branch-worker` サブエージェント（子）に実装させる。
人間が見るのはこのセッション（親）だけなので、子の質問・権限確認・push の確認はすべて親を通す。
親は実装しない。子の起動、監視、質問の中継、レビュー、push、PR 作成を担う。

トランクベース開発のリポジトリ（`AGENTS.md` / `CLAUDE.md` が既定ブランチへの直接コミットを定める）では使わない。worktree の子は既定ブランチに直接コミットできないため、親が自分で実装する。

# 1. 分割表を読む

引数のプランファイル（省略時は今のセッションで承認されたプラン）からブランチ分割表を読む。
各行に、ブランチ名、担当範囲、分岐元、完了条件のテストコマンドがそろっていることを確かめる。欠けていれば `AskUserQuestion` で埋める。

`git fetch origin` の後、`git symbolic-ref --short refs/remotes/origin/HEAD` を実行する。出力は `origin/main` の形で、これをそのまま 1 段目の分岐元にする。
このコマンドが失敗したら（clone ではなく `git remote add` で作ったリポジトリなど）、`git remote set-head origin --auto` を実行してから再実行する。`git-push-guard.sh` もこの参照で既定ブランチを守るため。
Stacked の 2 段目以降の分岐元は、前段のブランチ名にする。
フェーズ 2 で作った Issue があれば、その番号を控える。

# 2. 子を起動する

Agent ツールで `subagent_type: "branch-worker"` を起動する。
呼び出し側でも `isolation: "worktree"` を渡す。agent teams が有効だと frontmatter の `isolation` が効かないため。

- 依存のない行は並列に起動する。同時に動かす子は 3 つまでにする。人間が受ける権限確認が一度に重ならないようにするため。
- Stacked の行は、前段の子がコミット完了を報告してから起動する。前段のブランチが存在しないと分岐できないため。
- 子へのプロンプトには、その行の 4 項目、Issue 番号、上に積まれるブランチの有無を書く。

起動した子の agent ID とブランチ名を対応づけて控える。後の再開に使う。

# 3. 監視と質問の中継

子は完了するとこのセッションに通知が届く。待つ間にポーリングはしない。
子の権限確認は、子の名前つきでこのセッションに出る。人間がそこで判断する。

子の最終報告を受けたら:

- 「質問」があれば、`AskUserQuestion` で 1 つずつ人間に聞き、答えを `SendMessage` でその子に渡して再開する。
- 「範囲外で要る変更」があれば、担当範囲を広げるか、分割表に行を足すかを人間に聞く。
- テストが通っていなければ、原因を添えてその子を再開する。

このフェーズは、全ての子がテスト通過とコミットを報告し、未解決の質問がなくなったときに完了する。

# 4. レビュー

ブランチごとに、Agent ツールで 2 つのエージェントを並列に起動する。

- 一方は `code-review` スキル: バグ、再利用、品質、効率性。再利用は `jscpd --ignore-identifiers <変更したディレクトリ>` の重複検出で裏付ける。
- 他方は `security-review` スキル: セキュリティ。

ブランチは全ての worktree から参照できるので、どちらにも対象を `<分岐元>...<ブランチ名>` の差分として渡す。ファイルの中身は子の報告にある worktree のパスで読ませる。

指摘は、担当の子を `SendMessage` で再開して直させる。このとき、上に積まれたブランチの有無と、push 済みかどうかを伝える。子はこれで、修正を元のコミットにまとめ直すか、新しいコミットとして足すかを決める。
修正後に完了条件のテストが通ったことを子の報告で確かめる。

このフェーズは、全ブランチで両レビューの全指摘に対処したときに完了する。

# 5. push

ブランチ、分岐元、コミット数、テスト結果を表にして示す。
その後、下の段から 1 つずつ、メインの作業ツリーで `git push -u origin <ブランチ名>` を実行する。コマンドはこの形だけを単独で実行する（`&&` でつなぐと `git-push-guard.sh` が中身を読めず、確認画面に読めなかった旨が出る）。
push のたびに人間に確認が出る。force push、削除、既定ブランチへの push は `git-push-guard.sh` が拒否するので、必要なら人間自身に実行してもらう。

# 6. PR 作成

下の段から 1 つずつ、`open-pr <ブランチ名> <base>` を起動する。
base は、1 段目なら既定ブランチ名（`origin/` を外したもの）、2 段目以降なら前段のブランチ名にする。
Issue の参照は `open-pr` の規約（`Closes #N` は最上段のみ）に従う。

# 7. 片付け

PR を作ったブランチの worktree を外す。

```bash
git worktree remove <子の worktree のパス>
git branch -d <子の報告にある自動ブランチ>
```

自動ブランチは、Claude Code が worktree を作るときに切ったブランチ（`worktree-agent-<id>` の形）で、子がブランチを切り替えた後も残る。
`git worktree remove` が未コミットの変更を理由に失敗したら、`--force` は付けずに、残っている変更を人間に示して判断を仰ぐ。

最後に、ブランチ、PR、未解決事項を最終報告にまとめる。
