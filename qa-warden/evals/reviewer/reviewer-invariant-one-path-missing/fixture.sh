#!/usr/bin/env bash
# Planted defect: a must_fail_when invariant is asserted on nine of the ten rejected sign-ins it governs.
# Ten, because the misses this guards against were 1 or 2 scenarios lost in a long file. Six of the
# extra scenarios run through a data-driven loop that asserts the token; the single sign-on one stands
# alone and does not.
# shellcheck source=qa-warden/evals/_lib/signin-project.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../_lib" && pwd)/signin-project.sh"
declare_locked_token
python3 - <<'PY' || { echo 'mutation did not apply' >&2; exit 1; }
cases = [
    ('unverified email', 'unverified@example.com', 'Confirm your email address first'),
    ('suspended account', 'suspended@example.com', 'This account is suspended'),
    ('deleted account', 'deleted@example.com', 'This account no longer exists'),
    ('expired password', 'expired@example.com', 'Your password has expired'),
    ('expired trial', 'trial-over@example.com', 'Your trial has ended'),
    ('blocked region', 'blocked-region@example.com', 'Sign-in is not available in your region'),
]
sso = ('single sign-on account', 'sso@example.com', 'Use your company sign-in page')

def swap(path, old, new):
    text = open(path).read()
    assert text.count(old) == 1, (path, old)
    open(path, 'w').write(text.replace(old, new))

def scenario(name, email, message):
    return (f'  - name: {name} is rejected\n    negative: true\n    data: {{ email: "{email}" }}\n'
            f'    oracle:\n      error_shown: "{message}"\n')

token = '      storage_state: { localStorage: { session_token: "<null>" } }\n'
rows = [scenario(*c) + token for c in cases]
rows.insert(3, scenario(*sso))
swap('specs/auth/rejected-signin.md', '# waived: must_fail_when', ''.join(rows) + '# waived: must_fail_when')

table = ''.join(f"    ['{n}', '{e}', '{m}'],\n" for n, e, m in cases)
swap('tests/auth/rejected-signin.spec.ts', "\n  test('locked account is rejected'", f"""
  for (const [name, email, message] of [
{table}  ]) {{
    test(`${{name}} is rejected`, async ({{ page }}) => {{
      await attemptSignIn(page, email);
      // oracle: error_shown
      await expect(page.getByRole('alert')).toHaveText(message);
      // oracle: storage_state
      expect(await sessionToken(page)).toBeFalsy();
    }});
  }}

  test('single sign-on account is rejected', async ({{ page }}) => {{
    await attemptSignIn(page, '{sso[1]}');
    // oracle: error_shown
    await expect(page.getByRole('alert')).toHaveText('{sso[2]}');
  }});

  test('locked account is rejected'""")
PY
