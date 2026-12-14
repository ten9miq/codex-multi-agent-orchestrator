# 設計判断

## 2026-12-14　難しい独立実装をWorker Astraに移行

複雑な実装の品質を優先し、worker_sol を worker_astra（GPT-6.3 Astra / high / Standard）に置き換えました。通常の独立実装はWorker Luna、読み取り専用のレビューはExpertが担当します。旧Worker Solは過去のログ解析と移行処理でのみ扱います。

## 2026-12-14　Astraが直接担当する構成

分類・引き継ぎの重複を減らすため、自動振り分けと段階的な昇格を廃止しました。独立性や並列化に効果がある場合に限り4役へ委譲します。重要なレビューではAstra XHighに新しい文脈で反例やリスクの検証を依頼します。通常の依頼に二重レビューを課しません。

Root、Worker Astra、ExpertにはStandardを指定します。ScoutとWorker Lunaには将来の個別指定に備えてFastの指定を残します。現行の子エージェントはRootの速度設定を継承するため、個別の指定が適用されたとはみなしません。

以下は変更前の記録です。現在の動作は[構成図](ARCHITECTURE.md)を参照してください。

## 2026-10-03: allStandard baseline

Rootと全active roleを `service_tier = "default"` に統一します。model・effort・872K windowは維持し、archived Terraは再登録しません。`fast_mode = true` は選択機能を残すだけでFast要求ではありません。設定の静的検証は実際のrequest tierの証明ではなく、速度・利用枠への効果も未実測です。

以下の2026-10-01節は変更前の判断記録です。Fast設定はこのallStandard方針で置き換えます。

## 2026-10-01: 薄いLuna Routerと6.1 Sol主担当

変更前はLuna Medium RootからScout、Luna Worker、Sol Medium Worker、Sol Controllerへタスクを分類していました。変更後はRootをGPT-6 Luna / medium / Fastに維持し、会話内だけで確実に完結する単純処理以外をGPT-6.1 Sol / high / Standard Controllerへ渡します。

Directにファイルの読取り・編集・調査・検証を含めません。完全指定されたファイルの誤字修正もSolへ渡します。Rootは振り分け前に調査せず、専門的な再分析もせず、主担当のUSER_RESULTを配送します。

## Controllerを通常受付にする

Controllerは調査・判断・実装・検証・最終回答まで通常は自身で完遂します。Workerを起動してから同じSolのControllerへ渡し直すhopを減らします。Leaf-firstを必須にせず、独立性・明確な所有範囲・待ち時間削減の利益がある場合だけScout、Worker、Expertを起動します。

WorkerはControllerが切り出した独立実装、Scoutはread-only事実収集、Expertは局所的な難しい分析に使います。Rootからの直接起動は明示role指定に限ります。Astraは重要な不確実性が残る高失敗コスト問題の例外です。

## Luna系をFastにする

RootとScoutはGPT-6 Luna / medium / Fast、Luna Workerはhigh / Fast、Sol ControllerとWorkerはGPT-6.1 Sol / high / Standard、Expertは6.1 Sol / xhigh / Standard、Astraはhigh / Standardです。すべてのroleにservice_tierを明示して意図しない継承を防ぎます。

Fastの追加クレジット・API料金は同モデルStandardの2倍、プラン内利用枠は2.5倍です。これは速度向上率ではありません。2026-10-01確認の[公式速度説明](https://learn.chatgpt.com/docs/agent-configuration/speed)と[6.1 Sol API料金](https://developers.openai.com/api/docs/models/gpt-6.1-sol)に基づきます。Luna系のFastが全体時間をどれだけ改善するかは未実測です。

## 評価とrollback条件

| 観点 | 期待・評価方法 | rollbackまたは調整条件 |
|---|---|---|
| token / cost | 親子・再試行を合算し、APIと追加クレジットを別推計する | Solへ渡す増分が手戻り・品質改善に見合わない場合、実測した範囲だけLeaf利用を再検討 |
| 完遂率 | 検証PASSと受入条件達成を確認する | 未完遂や誤ったDirect処理が増えたらrouting指示を修正 |
| high effort | 6.1 Sol mediumとの同条件比較 | highの改善が総消費・時間に見合わない課題だけmediumを検討 |
| Fast | 実効tierを観測し、Standardとの総時間・利用枠を比較 | 利益が小さい場合はLuna系のFastを個別に戻す |
| context | 既存872K上限を維持し、実入力・compactを観測 | 常時長文脈による消費増を確認した場合だけ上限を再検討 |

追加クレジット単価からプラン内利用枠を換算しません。effortやmodel単価からタスク総費用の比率を断定しません。並行利用やリセットの影響を除けない利用枠観測は不明とします。

## 検証範囲

TOML解析、installerの既存設定保持、合成rolloutによるMetrics単体テストは静的・ローカルの検証です。実際のmodel・effort・tierの継承、自然言語routing、品質・費用への効果はCodex再起動後の新規sessionで別途確認します。設定値しかない場合やtier欠落のrolloutで実効速度をPASSにしません。

Leafの再委譲禁止、必要情報だけのpacket、重複作業と成功済み検証の反復抑制、受動Metricsを維持します。wait/statusの設計は[`WAIT-POLLING.md`](WAIT-POLLING.md)、以前の経緯は[`ROUTER-HISTORY.md`](ROUTER-HISTORY.md)です。
