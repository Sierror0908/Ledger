"""Check which PRs may reuse a maintainer's local Android build."""
import unittest
from unittest.mock import patch

import ci


class RoutingTest(unittest.TestCase):
    def setUp(self):
        self.pr = {'user': {'id': 1}, 'head': {'sha': 'abc', 'repo': {'id': 2}},
                   'base': {'sha': 'def'}}
        self.payload = {'repository': {'full_name': 'test/test', 'id': 2, 'owner': {'id': 1}},
                        'pull_request': self.pr}
        self.result = {'context': ci.CONTEXT, 'creator': {'id': 1}, 'state': 'success',
                       'description': 'Verified tree xyz'}

    def choose(self, changes=b'app/lib/main.dart\0', rows=None):
        with patch.object(ci, 'git', side_effect=['def', 'abc']), \
                patch.object(ci.subprocess, 'check_output', return_value=changes), \
                patch.object(ci, 'read', return_value=ci.json.dumps(rows or [])):
            return ci.route('pull_request', self.payload, 'xyz')

    def test_no_duplicate_push_build_and_manual_forces_full(self):
        self.assertEqual(ci.route('push', {}, ''), 'metadata')
        self.assertEqual(ci.route('workflow_dispatch', {}, ''), 'full')

    def test_only_documents(self):
        self.assertEqual(self.choose(b'README.md\0docs/build.md\0'), 'docs')
        self.assertEqual(self.choose(b'README.md\0app/lib/main.dart\0'), 'full')
        self.assertEqual(self.choose(b'docs/images/ledger.svg\0'), 'full')
        self.assertEqual(self.choose(b'app/android/app/src/main/assets/ledger-agent.md\0'), 'full')

    def test_owner_ci_updates_and_forks(self):
        self.assertEqual(self.choose(b'tools/ci.py\0docs/build.md\0'), 'workflow')
        self.pr['head']['repo']['id'] = 99
        self.assertEqual(self.choose(b'tools/ci.py\0', [self.result]), 'full')
        self.assertEqual(self.choose(rows=[self.result]), 'full')

    def test_only_current_success_from_owner_for_exact_tree(self):
        self.assertEqual(self.choose(rows=[self.result]), 'local')
        for altered in [{'creator': {'id': 3}}, {'description': 'Verified tree other'},
                        {'state': 'failure'}, {'state': 'pending'}]:
            self.assertEqual(self.choose(rows=[{**self.result, **altered}, self.result]), 'full')
        self.assertEqual(self.choose(rows=[{**self.result, 'context': 'other'}]), 'full')
        self.assertEqual(self.choose(), 'full')

    def test_mismatched_base_is_not_accepted(self):
        self.pr['base']['sha'] = 'changed'
        with self.assertRaises(SystemExit):
            self.choose(rows=[self.result])


if __name__ == '__main__':
    unittest.main()
