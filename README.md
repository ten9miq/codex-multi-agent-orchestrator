# Codex のエージェント設定

GPT-6.3 Astra が通常の調査・実装・検証を直接担当します。独立した調査や並列実装、重要なレビューを任せる場合だけ、専門役を呼び出します。

| 担当 | モデル | 推論強度 | 速度 | 対象 |
|---|---|---|---|---|
| Root | GPT-6.3 Astra | high | Standard | 依頼全体と最終判断 |
| scout | GPT-6 Luna | medium | Fast | 読み取り専用の探索 |
| worker_luna | GPT-6 Luna | high | Fast | 範囲が明確な実装 |
| worker_astra | GPT-6.3 Astra | high | Standard | 難しい独立実装 |
| expert | GPT-6.3 Astra | xhigh | Standard | 読み取り専用の独立レビュー・原因分析 |

表の速度は各TOMLの指定値です。[子エージェントの速度はRootの設定を継承します](https://learn.chatgpt.com/docs/agent-configuration/subagents)。LunaのFast指定は将来の個別指定に備えて残しており、既定のRootではStandardが適用されます。

## 読み取り専用での利用

ScoutとExpertには変更を禁止しています。[Codexの権限仕様](https://learn.chatgpt.com/docs/agent-configuration/subagents#approvals-and-sandbox-controls)により、子は親の実効権限を継承します。書き込みを技術的に禁止する場合は、親も読み取り専用で起動します。例として `codex exec --sandbox read-only "expert で指定した差分をレビューしてください"` が使えます。書き込み可能な親の下では子の指示による制約です。

## 導入と更新

Windows の PowerShell 7 でリポジトリのルートから実行します。既存の個別設定を事前に確認し、特に個人用の `AGENTS.md` を変更している場合は必要な指示を残してください。

```powershell
$homeDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
$save = Join-Path $homeDir ("backups/agent-config-" + (Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
New-Item -ItemType Directory -Path $save | Out-Null
foreach ($name in 'config.toml','AGENTS.md','agents','metrics') {
    $item = Join-Path $homeDir $name
    if (Test-Path -LiteralPath $item) { Copy-Item -LiteralPath $item -Destination $save -Recurse }
}
.\scripts\install.ps1 -CodexHome $homeDir -InstallRootInstructions -WhatIf
.\scripts\install.ps1 -CodexHome $homeDir -InstallRootInstructions
```

- `-WhatIf` は書込みを行いません。`-InstallRootInstructions` を省略すると既存のRoot指示が残ります。旧ルーティングから移行する場合は指定してください。
- テンプレートのモデル・推論強度・速度・コンテキスト長・応答スタイルと、管理対象の機能・役割を反映します。通知、MCP、信頼済みプロジェクト、他の役割や独自機能は保持します。旧Controller 2種、Worker Terra、Worker Solの定義はバックアップに移します。
- ローカルの設定、認証情報、セッション、集計データは配布しません。既存の `state.json` と `routing-metrics.jsonl` は更新時にも保持します。
- 新しいセッションで[動作確認](metrics/docs/SMOKE.md)を行います。既存の会話には以前の指示や役割が残る場合があります。

## 検証と復元

Python 3.11 以降と PowerShell 7 を使います。導入テストは一時ディレクトリで実行します。

```powershell
python -B -m unittest discover -s scripts
python -B -m unittest discover -s metrics
```

元に戻す場合はCodexの作業を止め、上の `$save` から `config.toml`、`AGENTS.md`、`agents` の定義と `metrics` のプログラム・資料を元の場所に戻します。移行後に増えた集計データは上書きしません。再起動後に新しいセッションで確認します。

[構成図](docs/ARCHITECTURE.md) ・ [設計判断](docs/DESIGN-DECISIONS.md) ・ [旧構成の履歴](docs/ROUTER-HISTORY.md) ・ [待機方針](docs/WAIT-POLLING.md) ・ [計測](metrics/README.md)
