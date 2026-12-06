---
paths:
  - "**/{package.json,pyproject.toml,Cargo.toml,go.mod,mise.toml,.mise.toml,.tool-versions}"
  - "**/.github/workflows/*.{yml,yaml}"
  - "**/runtime/config.toml"
---

# mise

パッケージやツールの最新版・公開日は、レジストリの API を curl で叩かずに mise で調べる。インストールも設定の変更もしない。

- 最新版: `mise latest <backend>:<name>`
- 公開日付きの一覧: `mise ls-remote --json <backend>:<name> | jq -c '[.[] | select(.prerelease | not)][-1]'`（`created_at` が公開日。GitHub はリリースの URL も付く）

| 調べる先 | backend の書き方 |
| --- | --- |
| GitHub Releases | `github:<owner>/<repo>` |
| npm | `npm:<package>` |
| PyPI | `pipx:<package>` |
| crates.io | `cargo:<crate>` |
| Go モジュール | `go:<module>` |
| aqua の登録ツール | `aqua:<owner>/<repo>` |

公開から日が浅い版を避けるときは `--minimum-release-age 7d` のように足す（`2024-06-01` のような日付も取る）。

## 系列の選び方

ランタイムの系列は、サポート終了まで半年を切ったら次の基準で選び直す。サポート終了日は endoflife.date の API（`https://endoflife.date/api/<product>.json`）で確かめる。

| 種類 | 選ぶ系列 |
| --- | --- |
| Node.js | Maintenance LTS と Active LTS の 2 系列を入れ、Maintenance LTS を先頭（既定）に置く。奇数系列は使わない |
| Python / Ruby | 最新系列の 1 つ前 |
| Go / Terraform | サポートされる新しい 2 系列のうち新しい方。x.y.0 は避け、x.y.1 以降にする |
| Rust | 最新の stable |
| 上記以外のツール | 最新の安定版。rc / beta / alpha は使わない |

Node.js 以外は 1 系列だけ入れる。別の版が要るプロジェクトは、そのプロジェクトの `mise.toml` などで固定する。

系列の中では最新の版を選ぶ。`mise latest <tool>@<系列>` がその版を返す。
