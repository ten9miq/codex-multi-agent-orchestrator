param(
    [string]$CodexHome = $env:CODEX_HOME,
    [switch]$WhatIf,
    [switch]$InstallRootInstructions
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($CodexHome)) {
    $CodexHome = Join-Path $env:USERPROFILE '.codex'
}

$repoRoot = Split-Path -Parent $PSScriptRoot
$source = Join-Path $repoRoot 'config.example.toml'
$destination = Join-Path $CodexHome 'config.toml'
$sourceAgents = Join-Path $repoRoot 'agents'
$destinationAgents = Join-Path $CodexHome 'agents'
$sourceMetrics = Join-Path $repoRoot 'metrics'
$destinationMetrics = Join-Path $CodexHome 'metrics'
$sourceRootInstructions = Join-Path $repoRoot 'AGENTS.md'
$destinationRootInstructions = Join-Path $CodexHome 'AGENTS.md'

$managedTopLevelKeys = @(
    'model',
    'model_reasoning_effort',
    'model_context_window',
    'personality',
    'service_tier'
)

$rolePattern = '^agents\.(scout|expert|worker_luna|worker_astra|worker_sol|controller_sol|controller_astra|worker_terra)$'
$roleFiles = @('scout.toml', 'worker-luna.toml', 'worker-astra.toml', 'expert.toml')
$retiredFiles = @('controller-sol.toml', 'controller-astra.toml', 'worker-terra.toml', 'worker-sol.toml')
$managedKeys = @{
    'features' = @('fast_mode', 'multi_agent', 'js_repl', 'terminal_resize_reflow', 'memories')
    'features.multi_agent_v2' = @('enabled', 'max_concurrent_threads_per_session', 'min_wait_timeout_ms', 'default_wait_timeout_ms', 'max_wait_timeout_ms')
    'agents' = @('default_subagent_model', 'default_subagent_reasoning_effort', 'max_depth')
}

function Get-MergedConfigText {
    param(
        [string]$ExistingText,
        [string]$TemplateText
    )

    $managedKeyPattern = '^\s*(?:' + (($managedTopLevelKeys | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')\s*='
    $remainingTopLevel = New-Object System.Collections.Generic.List[string]
    $remainingSections = New-Object System.Collections.Generic.List[string]
    $pendingTopLevelComments = New-Object System.Collections.Generic.List[string]
    $currentSection = ''
    $extra = @{}
    foreach ($key in $managedKeys.Keys) {
        $extra[$key] = [System.Collections.Generic.List[string]]::new()
    }

    foreach ($line in ($ExistingText -split "`r?`n")) {
        $sectionMatch = [regex]::Match($line, '^\s*\[\[?(.+?)\]\]?\s*(?:#.*)?$')
        if ($sectionMatch.Success) {
            $currentSection = $sectionMatch.Groups[1].Value
            $pendingTopLevelComments.Clear()
        }

        $managedSection = $managedKeys.ContainsKey($currentSection) -or $currentSection -match $rolePattern
        if ($currentSection -eq '') {
            $isCommentOrBlank = [string]::IsNullOrWhiteSpace($line) -or $line.TrimStart().StartsWith('#')
            if ($isCommentOrBlank) {
                [void]$pendingTopLevelComments.Add($line)
                continue
            }
            if ($line -match $managedKeyPattern) {
                $pendingTopLevelComments.Clear()
                continue
            }
            foreach ($pendingLine in $pendingTopLevelComments) {
                [void]$remainingTopLevel.Add($pendingLine)
            }
            $pendingTopLevelComments.Clear()
            [void]$remainingTopLevel.Add($line)
            continue
        }
        # 同じ表の管理外キーはテンプレートの対応する表に戻す。
        if ($managedKeys.ContainsKey($currentSection)) {
            if ($sectionMatch.Success) { continue }
            if ($line -match '^\s*(#.*)?$') {
                $pendingTopLevelComments.Add($line)
            } elseif ($line -match '^\s*([\w-]+)\s*=' -and $managedKeys[$currentSection] -ccontains $Matches[1]) {
                $pendingTopLevelComments.Clear()
            } else {
                $extra[$currentSection].AddRange($pendingTopLevelComments)
                $pendingTopLevelComments.Clear()
                $extra[$currentSection].Add($line)
            }
            continue
        }
        if (-not $managedSection) {
            [void]$remainingSections.Add($line)
        }
    }

    $templateLines = $TemplateText -split "`r?`n"
    $mergedLines = New-Object System.Collections.Generic.List[string]
    $insertedTopLevel = $false
    # テンプレート末尾の区切りと管理外設定の先頭空行を重ねない。
    while ($remainingTopLevel.Count -and [string]::IsNullOrWhiteSpace($remainingTopLevel[0])) {
        $remainingTopLevel.RemoveAt(0)
    }
    foreach ($kept in $extra.Values) {
        while ($kept.Count -and [string]::IsNullOrWhiteSpace($kept[0])) { $kept.RemoveAt(0) }
    }
    $previous = ''
    foreach ($line in $templateLines) {
        if ($line -match '^\[([^\]]+)\]$') {
            if ($extra.ContainsKey($previous) -and $extra[$previous].Count) {
                $mergedLines.AddRange($extra[$previous])
            }
            $previous = $Matches[1]
        }
        $isSection = $line -match '^\s*\['
        if ($isSection -and -not $insertedTopLevel) {
            foreach ($topLevelLine in $remainingTopLevel) {
                [void]$mergedLines.Add($topLevelLine)
            }
            if ($remainingTopLevel.Count -gt 0) {
                [void]$mergedLines.Add('')
            }
            $insertedTopLevel = $true
        }
        [void]$mergedLines.Add($line)
    }
    if (-not $insertedTopLevel) {
        foreach ($topLevelLine in $remainingTopLevel) {
            [void]$mergedLines.Add($topLevelLine)
        }
    }
    [void]$mergedLines.Add('')
    foreach ($line in $remainingSections) {
        [void]$mergedLines.Add($line)
    }
    return (($mergedLines -join "`r`n").TrimEnd() + "`r`n")
}

function Write-Utf8NoBom {
    param([string]$Path, [string]$Text)
    $encoding = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $encoding)
}

function Get-ManagedConfigLines {
    param([string]$Text)

    $managedKeyPattern = '^\s*(?:' + (($managedTopLevelKeys | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')\s*='
    $lines = New-Object System.Collections.Generic.List[string]
    $currentSection = ''
    foreach ($line in ($Text -split "`r?`n")) {
        $normalizedLine = $line.TrimStart([char]0xFEFF)
        $sectionMatch = [regex]::Match($normalizedLine, '^\s*\[\[?(.+?)\]\]?\s*(?:#.*)?$')
        if ($sectionMatch.Success) {
            $currentSection = $sectionMatch.Groups[1].Value
        }
        $managedSection = $managedKeys.ContainsKey($currentSection) -or $currentSection -match $rolePattern
        $isCommentOrBlank = [string]::IsNullOrWhiteSpace($normalizedLine) -or $normalizedLine.TrimStart().StartsWith('#')
        if ($managedKeys.ContainsKey($currentSection) -and -not $sectionMatch.Success) {
            if ($normalizedLine -notmatch '^\s*([\w-]+)\s*=' -or $managedKeys[$currentSection] -cnotcontains $Matches[1]) { continue }
        }
        $topLevel = ($currentSection -eq '' -and $normalizedLine -match $managedKeyPattern)
        $managedLine = ($managedSection -and ($sectionMatch.Success -or $normalizedLine -match '='))
        if (-not $isCommentOrBlank -and ($topLevel -or $managedLine)) {
            [void]$lines.Add($normalizedLine)
        }
    }
    return @($lines)
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$templateText = [System.IO.File]::ReadAllText($source, $utf8NoBom)
$existingConfig = Test-Path -LiteralPath $destination

if ($WhatIf) {
    if ($existingConfig) {
        Write-Host "既存config.tomlをマージします（dry-run）: $destination"
        $existingText = [System.IO.File]::ReadAllText($destination, $utf8NoBom)
        $existingManaged = @(Get-ManagedConfigLines -Text $existingText)
        $templateManaged = @(Get-ManagedConfigLines -Text $templateText)
        $managedDiff = Compare-Object -ReferenceObject $existingManaged -DifferenceObject $templateManaged
        if ($null -eq $managedDiff) {
            Write-Host '管理対象の変更はありません。'
        } else {
            Write-Host '管理対象の変更予定（保持対象のnotify/MCP/projects等は表示・変更しません）:'
            foreach ($item in $managedDiff) {
                if ($item.SideIndicator -eq '<=') {
                    Write-Host "- $($item.InputObject)"
                } else {
                    Write-Host "+ $($item.InputObject)"
                }
            }
        }
    } else {
        Write-Host "config.example.tomlを新規配置します（dry-run）: $destination"
        Write-Host '新規配置のため、管理対象の全設定が追加されます。'
    }
    Write-Host "4役の設定を配置します（dry-run）: $destinationAgents"
    foreach ($name in $retiredFiles) {
        if (Test-Path -LiteralPath (Join-Path $destinationAgents $name)) {
            Write-Host "バックアップへ退避予定: $name"
        }
    }
    Write-Host "Metricsを配置します（dry-run）: $destinationMetrics"
    if ($InstallRootInstructions) {
        Write-Host "Root指示をバックアップ後に配置します（dry-run）: $destinationRootInstructions"
    } else {
        Write-Host 'Root指示は変更しません。適用する場合は -InstallRootInstructions を指定してください。'
    }
    exit 0
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fffffff'
$archive = Join-Path $CodexHome "backups/astra63-install-$stamp/agents"
New-Item -ItemType Directory -Force -Path $CodexHome | Out-Null
if (Test-Path -LiteralPath $destination) {
    $backup = "$destination.backup-$stamp"
    Copy-Item -LiteralPath $destination -Destination $backup
    Write-Host "既存config.tomlをバックアップしました: $backup"
    $existingText = [System.IO.File]::ReadAllText($destination, $utf8NoBom)
    Write-Utf8NoBom -Path $destination -Text (Get-MergedConfigText -ExistingText $existingText -TemplateText $templateText)
    Write-Host "公開テンプレートの管理対象だけを既存config.tomlへマージしました: $destination"
} else {
    Write-Utf8NoBom -Path $destination -Text $templateText
    Write-Host "公開テンプレートを新規配置しました: $destination"
}
New-Item -ItemType Directory -Force -Path $destinationAgents | Out-Null
foreach ($name in ($retiredFiles + $roleFiles)) {
    $old = Join-Path $destinationAgents $name
    if (Test-Path -LiteralPath $old -PathType Leaf) {
        New-Item -ItemType Directory -Force -Path $archive | Out-Null
        if ($name -in $retiredFiles) {
            Move-Item -LiteralPath $old -Destination $archive
            Write-Host "旧定義を退避しました: $archive/$name"
        } else {
            Copy-Item -LiteralPath $old -Destination $archive
        }
    }
}
foreach ($name in $roleFiles) {
    Copy-Item -LiteralPath (Join-Path $sourceAgents $name) -Destination $destinationAgents -Force
}
New-Item -ItemType Directory -Force -Path $destinationMetrics | Out-Null
Get-ChildItem -LiteralPath $sourceMetrics -File |
    Where-Object { $_.Extension -eq '.py' -or $_.Name -in @('README.md','cost-weights.json','codex-credit-rates.json') } |
    Copy-Item -Destination $destinationMetrics -Force
$metricsDocs = Join-Path $destinationMetrics 'docs'
New-Item -ItemType Directory -Force -Path $metricsDocs | Out-Null
Get-ChildItem -LiteralPath (Join-Path $sourceMetrics 'docs') -File -Filter '*.md' |
    Copy-Item -Destination $metricsDocs -Force
if ($InstallRootInstructions) {
    if (Test-Path -LiteralPath $destinationRootInstructions) {
        $instructionsBackup = "$destinationRootInstructions.backup-$stamp"
        Copy-Item -LiteralPath $destinationRootInstructions -Destination $instructionsBackup
        Write-Host "既存AGENTS.mdをバックアップしました: $instructionsBackup"
    }
    Copy-Item -LiteralPath $sourceRootInstructions -Destination $destinationRootInstructions -Force
    Write-Host "Root指示を適用しました: $destinationRootInstructions"
}
Write-Host "公開テンプレートを適用しました: $destination"
Write-Host "agent設定を適用しました: $destinationAgents"
Write-Host "Metricsを適用しました: $destinationMetrics"
Write-Host '端末固有のnotify/MCP/projects設定を保持しました。'
