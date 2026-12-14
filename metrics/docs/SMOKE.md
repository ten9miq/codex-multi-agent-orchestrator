# 新規セッションの確認

導入後に新規セッションを開始し、[確認例](ROUTING-EVAL.md)を一つずつ実行します。複数の会話があるときはログにある対象RootのIDを指定してください。

```powershell
$smoke = Join-Path $HOME '.codex\metrics\smoke.py'
python $smoke --minutes 30 --table
python $smoke --minutes 30 --root-id $rootId --expect expert --table --context
```

`--expect` は `root`（子なし）、`scout`、`worker_luna`、`worker_astra`、`expert`（指定した子だけ）、`workers`（両Workerを各1体、順不同）を受け付けます。並列実行の時間の重なりはログで別途確認します。

ScoutとExpertでは全turnの sandbox_policy.type を確認します。親から継承した権限が read-only 以外、または未記録ならCHECKです。独立した権限制限は子のTOMLだけでは保証できません。

RootはAstra 6.3 high、ExpertはAstra 6.3 xhigh、Worker AstraはAstra 6.3 highでStandardです。ScoutはLuna medium、Worker LunaはLuna highでFastです。全員V2を想定し、未登録の役割・再委譲・親不在を検出します。

`--json` で各セッションの観測値と問題を取得できます。終了コード0は一致、1は不一致または未確認、2は入力条件の問題です。速度が欠損している場合はUNKNOWNで、設定から補わずCHECKとして報告します。静的な設定検証と分けて記録してください。
