"""Static configuration and isolated installer verification (no Codex model calls)."""
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import tomllib
import unittest

REPO = Path(__file__).resolve().parents[1]
PROFILE = {
    'scout': ('gpt-6-luna', 'medium', 'fast'),
    'worker_luna': ('gpt-6-luna', 'high', 'fast'),
    'worker_astra': ('gpt-6.3-astra', 'high', 'default'),
    'expert': ('gpt-6.3-astra', 'xhigh', 'default'),
}

def toml(path):
    return tomllib.loads(path.read_text(encoding='utf-8-sig'))

class ConfigurationTests(unittest.TestCase):
    def test_root_and_independent_role_tiers(self):
        config = toml(REPO / 'config.example.toml')
        self.assertEqual((config['model'], config['model_reasoning_effort'], config['service_tier']),
                         ('gpt-6.3-astra', 'high', 'default'))
        self.assertTrue(config['features']['fast_mode'])
        self.assertEqual(config['agents']['max_depth'], 1)
        self.assertEqual(config['features']['multi_agent_v2']['max_concurrent_threads_per_session'], 4)
        self.assertEqual({key for key, val in config['agents'].items() if isinstance(val, dict)}, set(PROFILE))
        for role, expected in PROFILE.items():
            with self.subTest(role=role):
                agent = toml(REPO / config['agents'][role]['config_file'])
                self.assertEqual((agent['model'], agent['model_reasoning_effort'], agent['service_tier']), expected)
                self.assertIn('再委譲しない', agent['developer_instructions'])
                self.assertNotIn('ESCALATE_', agent['developer_instructions'])
                if role in ('scout','expert'):
                    self.assertEqual(agent['sandbox_mode'], 'read-only')

class InstallerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.pwsh = shutil.which('pwsh')
        if cls.pwsh is None:
            bundled = Path(sys.executable).parent.parent / 'native' / 'powershell' / 'pwsh.exe'
            if bundled.exists():
                cls.pwsh = str(bundled)
        if cls.pwsh is None:
            raise unittest.SkipTest('PowerShell 7 is required for installer integration tests')

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='codex-astra63-install-')
        self.addCleanup(self.temporary.cleanup)
        self.home = Path(self.temporary.name)
        self.original = '''# old managed defaults
model = "gpt-6-sol"
model_reasoning_effort = "medium"
service_tier = "priority"
notify = ["local-notify", "turn-ended"]
custom_top_level = "preserved"
[features]
multi_agent = false
custom_feature = true
[features.multi_agent_v2]
custom_setting = 12
[agents]
default_subagent_model = "old-model"
[agents.worker_sol]
config_file = "agents/worker-sol.toml"
[agents.controller_sol]
description = "obsolete"
[agents.custom]
description = "keep"
[[skills.config]]
enabled = false
[mcp_servers.example]
url = "https://example.invalid/mcp"
[projects."C:/test project"]
trust_level = "trusted"
'''
        (self.home / 'config.toml').write_text(self.original, encoding='utf-8')
        (self.home / 'AGENTS.md').write_text('existing personal instructions\n', encoding='utf-8')

    def install(self, *options):
        result = subprocess.run([self.pwsh, '-NoProfile', '-File', str(REPO / 'scripts' / 'install.ps1'),
                                 '-CodexHome', str(self.home), *options], capture_output=True, text=True,
                                encoding='utf-8', errors='replace', timeout=60)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result.stdout

    def test_dry_run_does_not_write(self):
        before = {p.name: p.read_bytes() for p in self.home.iterdir()}
        preview = self.install('-InstallRootInstructions', '-WhatIf')
        self.assertIn('- [agents.worker_sol]', preview)
        self.assertIn('+ [agents.worker_astra]', preview)
        self.assertIn('- [agents.controller_sol]', preview)
        self.assertIn('+ [agents.expert]', preview)
        self.assertNotIn('custom_setting', preview)
        self.assertEqual(before, {p.name: p.read_bytes() for p in self.home.iterdir()})

    def test_install_preserves_unmanaged_settings_and_explicit_tiers(self):
        self.install('-InstallRootInstructions')
        config = toml(self.home / 'config.toml')
        self.assertEqual(config['notify'], ['local-notify', 'turn-ended'])
        self.assertEqual(config['custom_top_level'], 'preserved')
        self.assertEqual(config['mcp_servers']['example']['url'], 'https://example.invalid/mcp')
        self.assertEqual(config['projects']['C:/test project']['trust_level'], 'trusted')
        self.assertEqual(config['service_tier'], 'default')
        for role, expected in PROFILE.items():
            with self.subTest(role=role):
                agent = toml(self.home / config['agents'][role]['config_file'])
                self.assertEqual((agent['model'], agent['model_reasoning_effort'], agent['service_tier']), expected)
        self.assertEqual((self.home / 'AGENTS.md').read_bytes(), (REPO / 'AGENTS.md').read_bytes())
        backups = list(self.home.glob('config.toml.backup-*'))
        self.assertEqual(len(backups), 1)
        self.assertEqual(backups[0].read_text(encoding='utf-8'), self.original)
        self.assertEqual(len(list(self.home.glob('AGENTS.md.backup-*'))), 1)
        for name in ('cost-weights.json', 'codex-credit-rates.json'):
            rates = json.loads((self.home / 'metrics' / name).read_text(encoding='utf-8-sig'))
            self.assertIn('gpt-6.3-astra', rates['models'])
            self.assertIn('gpt-6.2-sol', rates['models'])

    def test_fresh_and_repeated_install(self):
        (self.home / 'config.toml').unlink()
        (self.home / 'AGENTS.md').unlink()
        self.install('-InstallRootInstructions')
        config = toml(self.home / 'config.toml')
        self.assertEqual(config, toml(REPO / 'config.example.toml'))
        self.assertEqual(len(list((self.home / 'agents').glob('*.toml'))), 4)
        self.install('-InstallRootInstructions')
        self.assertEqual(config, toml(self.home / 'config.toml'))

    def test_retire_old_agents_and_keep_other_data(self):
        agents = self.home / 'agents'
        agents.mkdir()
        metrics = self.home / 'metrics'
        metrics.mkdir()
        for name in ('state.json','routing-metrics.jsonl'):
            (metrics / name).write_text('history')
        retired = ('worker-sol.toml', 'worker-terra.toml', 'controller-sol.toml', 'controller-astra.toml')
        for name in retired:
            (agents / name).write_text('old')
        self.install('-WhatIf')
        self.assertFalse((self.home / 'backups').exists())
        self.install('-InstallRootInstructions')
        config = toml(self.home / 'config.toml')
        self.assertTrue(config['features']['custom_feature'])
        self.assertEqual(config['features']['multi_agent_v2']['custom_setting'], 12)
        self.assertEqual(config['agents']['custom']['description'], 'keep')
        self.assertNotIn('worker_sol', config['agents'])
        self.assertEqual(config['agents']['worker_astra']['config_file'], 'agents/worker-astra.toml')
        self.assertNotIn('controller_sol', config['agents'])
        self.assertFalse(config['skills']['config'][0]['enabled'])
        for name in retired:
            self.assertFalse((agents / name).exists())
            self.assertEqual(next((self.home / 'backups').rglob(name)).read_text(), 'old')
        for name in ('state.json','routing-metrics.jsonl'):
            self.assertEqual((metrics / name).read_text(), 'history')
        before = (self.home / 'config.toml').read_bytes()
        self.install('-InstallRootInstructions')
        self.assertEqual(toml(self.home / 'config.toml'), config)
        self.assertEqual(before, (self.home / 'config.toml').read_bytes())

    def test_default_install_keeps_root_instructions(self):
        self.install()
        self.assertEqual((self.home / 'AGENTS.md').read_text(encoding='utf-8'), 'existing personal instructions\n')
        self.assertEqual(list(self.home.glob('AGENTS.md.backup-*')), [])

if __name__ == '__main__':
    unittest.main()
