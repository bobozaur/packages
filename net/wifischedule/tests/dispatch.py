#!/usr/bin/python3
"""Run with the product CLI/helper and command doubles mounted in a container.

The test executes the public CLI. The native RF-kill updater is a required
command double; no test may control real radios, crontabs, UCI configuration or locks.
"""
import json
import os
from pathlib import Path
import subprocess

ROOT = Path('/state')
SCRIPT = '/usr/bin/wifi_schedule.sh'
MOCK = Path('/tests/mock-command.py')
assert Path('/usr/libexec/wifischedule-rfkill').read_bytes() == MOCK.read_bytes(), 'isolated native updater required'
(ROOT / 'bin').mkdir(exist_ok=True)
for command in ('uci', 'date', 'crontab', 'ucode', 'lock', 'service', 'logger', 'ubus'):
    path = ROOT / 'bin' / command
    if not path.exists():
        path.symlink_to(MOCK)
env = dict(os.environ, PATH='/state/bin:/usr/bin:/bin', TMPDIR='/state')


def fixture(enabled='1', now='1 23:00', clients=False):
    return {'entries': [], 'now': now, 'clients': ['02:00:00:00:00:01'] if clients else [],
            'crontab': '', 'config': {'wifi_schedule.@global[0].logging': '0',
            'wifi_schedule.@global[0].enabled': enabled,
            'wifi_schedule.@global[0].unload_modules': '0',
            'wifi_schedule.@global[0].recheck_interval': '10'}}


def entry(state, name='night', days='Monday', start='22:0', stop='6:05', force='0', enabled='1'):
    state['entries'].append(name)
    state['config'][f'wifi_schedule.{name}'] = 'entry'
    for key, value in dict(daysofweek=days, starttime=start, stoptime=stop,
                           forcewifidown=force, enabled=enabled).items():
        state['config'][f'wifi_schedule.{name}.{key}'] = value


def invoke(state, *args, status=0):
    table = Path('/etc/crontabs/root')
    if state.get('crontab_missing'):
        table.unlink(missing_ok=True)
    else:
        table.write_text(state['crontab'])
    (ROOT / 'state.json').write_text(json.dumps(state))
    (ROOT / 'events.jsonl').write_text('')
    result = subprocess.run(['/bin/bash', SCRIPT, *args], env=env, capture_output=True, text=True)
    assert result.returncode == status, (args, result.returncode, result.stderr)
    events = [json.loads(line) for line in (ROOT / 'events.jsonl').read_text().splitlines()]
    unlocks = [x for x in events if x[:2] == ['lock', '-u']]
    assert len(unlocks) == (0 if state.get('lock_failure') else 1), events
    assert not any(x[:2] == ['uci', 'commit'] for x in events), events
    return json.loads((ROOT / 'state.json').read_text()), events


def changed(events):
    return any(x[0] == 'wifischedule-rfkill' or x[:2] == ['uci', 'set'] for x in events)


# Cron generation and startup agree on overnight/week rollover and H:M input.
s = fixture(now='1 1:00'); entry(s, days='Sunday', start='22:0', stop='6:05')
s['crontab'] = '# retained comment\nMAILTO=local\n* * * * * echo unrelated\n'
s, events = invoke(s, 'cron')
assert f'0 22 * * 0 {SCRIPT} start entry:night\n' in s['crontab']
assert f'5 6 * * 1 {SCRIPT} stop entry:night\n' in s['crontab']
assert s['crontab'].startswith('# retained comment\nMAILTO=local\n')
assert s['config']['wireless.radio0.disabled'] == '0'

s = fixture(now='1 6:05'); entry(s, start='6:5', stop='06:05', force='1')
s, events = invoke(s, 'cron')
assert f'5 6 * * 1 {SCRIPT} forcestop entry:night\n' in s['crontab']
assert f'{SCRIPT} start entry:night' not in s['crontab']
assert s['config']['wireless.radio0.disabled'] == '1'

for case in ('global-disabled', 'entry-disabled', 'entry-deleted'):
    s = fixture(enabled='0' if case == 'global-disabled' else '1')
    if case != 'entry-deleted':
        entry(s, enabled='0' if case == 'entry-disabled' else '1')
    s['crontab'] = f'*/10 * * * * {SCRIPT} recheck entry:night\n'
    s, events = invoke(s, 'start', 'entry:night')
    assert not changed(events) and 'recheck entry:night' not in s['crontab'], case

# Current force/union policy supersedes stale cron verbs and pending retries.
for clients in (False, True):
    s = fixture(now='1 12:00', clients=clients); entry(s)
    del s['config']['wifi_schedule.night.forcewifidown']
    s, events = invoke(s, 'stop', 'entry:night')
    assert changed(events) == (not clients)
    assert ('recheck entry:night' in s['crontab']) == clients

# A failed station snapshot keeps the job until a complete, empty one.
s = fixture(now='1 12:00'); entry(s)
s['stations_error'] = True
s, events = invoke(s, 'stop', 'entry:night')
assert not changed(events) and 'recheck entry:night' in s['crontab']
s, events = invoke(s, 'recheck', 'entry:night')
assert not changed(events) and ['crontab', '-'] not in events
del s['stations_error']
s, events = invoke(s, 'recheck', 'entry:night')
assert changed(events) and 'recheck' not in s['crontab']

# Applying a schedule and rolling it back must preserve mixed radio states.
s = fixture(now='1 12:00'); entry(s)
radios = {'wireless.radio0.disabled': '0', 'wireless.radio1.disabled': '1'}
s['config'].update(radios)
for enabled in ('1', '0'):
    s['config']['wifi_schedule.@global[0].enabled'] = enabled
    s, events = invoke(s, 'cron-only')
    assert not changed(events) and radios.items() <= s['config'].items()
    assert ('entry:night' in s['crontab']) == (enabled == '1')

s = fixture(now='1 12:00', clients=True); entry(s)
s, events = invoke(s, 'forcestop', 'entry:night')
assert not changed(events) and 'recheck entry:night' in s['crontab']
assert events.count(['crontab', '-']) == 1
# A retry under sustained load must leave flash untouched, even when a
# different owner has also deferred shutdown since our previous attempt.
s['crontab'] += f'*/10 * * * * /bin/nice -n 19 {SCRIPT} recheck manual\n'
previous = s['crontab']
s, events = invoke(s, 'recheck', 'entry:night')
assert s['crontab'] == previous and ['crontab', '-'] not in events
s['config']['wifi_schedule.@global[0].recheck_interval'] = '15'
s['crontab_write_error'] = True
s, events = invoke(s, 'recheck', 'entry:night', status=1)
assert s['crontab'] == previous and not changed(events)
del s['crontab_write_error']
s, events = invoke(s, 'recheck', 'entry:night')
assert s['crontab'] == previous.replace('*/10', '*/15', 1)
assert events.count(['crontab', '-']) == 1
s['config']['wifi_schedule.night.forcewifidown'] = '1'
s, events = invoke(s, 'recheck', 'entry:night')
assert changed(events) and 'recheck' not in s['crontab']

s = fixture(now='1 12:00', clients=True); entry(s, force='1')
entry(s, 'day', start='8:00', stop='18:00')
s, events = invoke(s, 'forcestop', 'entry:night')
assert not changed(events) and 'recheck' not in s['crontab']

# A scheduled deferral cannot replace an independent pending manual stop.
s = fixture(now='1 12:00', clients=True); entry(s, name='cfg001abc')
s, events = invoke(s, 'stop', 'manual')
s, events = invoke(s, 'stop', 'entry:cfg001abc')
assert 'recheck manual' in s['crontab'] and 'recheck entry:cfg001abc' in s['crontab']
retry = dict(s, clients=[], wifi_failure=True)
retry, events = invoke(retry, 'recheck', 'entry:cfg001abc', status=7)
assert retry['crontab'] == s['crontab'] and ['crontab', '-'] not in events
del retry['wifi_failure']
retry, events = invoke(retry, 'recheck', 'manual')
assert changed(events) and 'recheck' not in retry['crontab']
s['config']['wifi_schedule.@global[0].enabled'] = '0'
s, events = invoke(s, 'recheck', 'entry:cfg001abc')
assert 'recheck manual' in s['crontab'] and 'recheck entry:cfg001abc' not in s['crontab']
s['clients'] = []
s, events = invoke(s, 'recheck', 'manual')
assert changed(events) and s['config']['wireless.radio0.disabled'] == '1'
s, events = invoke(s, 'start', 'manual')
assert s['config']['wireless.radio0.disabled'] == '0'

# A cron dispatch can be waiting on the same lock as Start. Once the
# installed retry is canceled it cannot act as a fresh Stop request.
for start in ('manual', 'entry:night'):
    for clients in (False, True):
        s = fixture(now='1 21:50', clients=True); entry(s)
        s, _ = invoke(s, 'stop', 'manual')
        s, _ = invoke(s, 'stop', 'entry:night')
        assert s['crontab'].count('recheck') == 2
        s['now'] = '1 22:00'
        s, _ = invoke(s, 'start', start)
        assert 'recheck' not in s['crontab']
        s['clients'] = fixture(clients=clients)['clients']
        for owner in ('manual', 'entry:night'):
            s, events = invoke(s, 'recheck', owner)
            assert not changed(events) and 'recheck' not in s['crontab']
            assert not any(e[0] == 'ucode' for e in events)

s = fixture(enabled='0'); entry(s, name='cfg001abc')
s['crontab'] = (f'*/10 * * * * {SCRIPT} recheck\n'
                f'*/10 * * * * /bin/nice -n 19 {SCRIPT} recheck manual\n')
s, events = invoke(s, 'recheck')
assert not changed(events) and s['crontab'].count('recheck') == 1
assert 'recheck manual' in s['crontab']

s = fixture(); entry(s, name='cfg001abc', days='Sunday')
s['crontab'] = (f'0 22 * * Sun {SCRIPT} start @entry[0]\n'
                f'*/10 * * * * {SCRIPT} recheck\n'
                f'*/10 * * * * {SCRIPT} recheck entry:cfg001abc\n'
                f'*/10 * * * * /bin/nice -n 19 {SCRIPT} recheck manual\n')
s, events = invoke(s, 'cron-only')
assert not changed(events) and '@entry[' not in s['crontab']
assert f'0 22 * * 0 {SCRIPT} start entry:cfg001abc' in s['crontab']
assert 'recheck entry:cfg001abc' in s['crontab'] and 'recheck manual' in s['crontab']
assert s['crontab'].count('recheck') == 2
s, events = invoke(s, 'forcestop', '@entry[0]')
assert not changed(events)

# sysupgrade restores the old crontab without running the package upgrade
# hook. The next boundary must work without any configuration change.
s = fixture(now='1 23:00')
entry(s, name='@entry[0]')
unrelated = (f'0 5 * * * test -x {SCRIPT} && echo installed\n'
             f'0 6 * * * {SCRIPT} start manual && echo manual\n'
             f'0 6 * * * {SCRIPT} start\n'
             f'0 6 1 * * {SCRIPT} start manual\n'
             f'0 7 * * * {SCRIPT} getmodules\n')
s['crontab'] = f'# retained\n{unrelated}5 6 * * 2 {SCRIPT} stop entry:cfg001abc\n'
s, events = invoke(s, 'startup')
assert s['crontab'].startswith('# retained\n' + unrelated) and 'entry:cfg001abc' not in s['crontab']
origin = next(line.split()[-1] for line in s['crontab'].splitlines() if ' stop ' in line)
assert origin.startswith('anonymous:0:')
s['now'] = '2 6:05'
s, events = invoke(s, 'stop', origin)
assert changed(events) and s['config']['wireless.radio0.disabled'] == '1'

# A bad later entry must not publish half a schedule.
unchanged = s['crontab']
entry(s, name='bad', stop='25:00')
s, events = invoke(s, 'cron-only', status=1)
assert s['crontab'] == unchanged and ['crontab', '-'] not in events

# Anonymous names and positions are both reusable. Removing an earlier
# section must not give an old retry the replacement's force policy.
s = fixture(now='1 12:00', clients=True)
entry(s, name='@entry[0]')
entry(s, name='@entry[1]', force='1')
s, events = invoke(s, 'cron-only')
origin = next(line.split()[-1] for line in s['crontab'].splitlines() if ' stop ' in line)
s, events = invoke(s, 'stop', origin)
assert not changed(events) and f'recheck {origin}' in s['crontab']
s, events = invoke(s, 'cron-only')
assert f'recheck {origin}' in s['crontab']
replacement = fixture(now='1 12:00', clients=True)
entry(replacement, name='@entry[0]', force='1')
# Replace the schedule between resolving a retry's owner and reading its
# force policy. The running dispatcher must use one consistent revision.
s['replace_after_read'] = replacement
concurrent, events = invoke(s, 'recheck', origin)
assert not changed(events) and f'recheck {origin}' in concurrent['crontab']
assert concurrent['entries'] == replacement['entries']
replacement['crontab'] = s['crontab']
s, events = invoke(replacement, 'cron-only')
assert f'recheck {origin}' not in s['crontab']
s, events = invoke(s, 'recheck', origin)
assert not changed(events)
new_origin = next(line.split()[-1] for line in s['crontab'].splitlines() if ' forcestop ' in line)
s, events = invoke(s, 'forcestop', new_origin)
assert changed(events)

# A visible but unsynced publication needs a reload and an error. A
# pre-publication failure leaves the committed radio state alone.
for code in (1, 2):
    s = fixture()
    s['publication_status'] = code
    _, events = invoke(s, 'start', 'manual', status=code)
    assert (['ubus', 'call', 'network.wireless', 'reload'] in events) == (code == 2)

# A user entry named manual is still a schedule-owned request.
s = fixture(now='1 12:00', clients=True); entry(s, name='manual')
s, events = invoke(s, 'stop', 'manual')
s, events = invoke(s, 'stop', 'entry:manual')
assert 'recheck manual' in s['crontab'] and 'recheck entry:manual' in s['crontab']
s['config']['wifi_schedule.@global[0].enabled'] = '0'
s, events = invoke(s, 'forcestop', 'entry:manual')
assert not changed(events) and 'recheck manual' in s['crontab']
assert 'recheck entry:manual' not in s['crontab']

s = fixture(); s['lock_failure'] = True
_, events = invoke(s, 'start', 'manual', status=1)
assert not changed(events)
for action in ('start', 'stop', 'forcestop'):
    s = fixture(); s['wifi_failure'] = True
    invoke(s, action, 'manual', status=7)

# A job updates cron's files without restarting or replacing its parent daemon.
for action, now in [('start', '1 23:00'), ('forcestop', '1 12:00')]:
    s = fixture(now=now); entry(s, force='1'); s['cron_context'] = True
    _, events = invoke(s, action, 'entry:night')
    assert changed(events)
s = fixture(enabled='0'); s['cron_running'] = False
s, events = invoke(s, 'cron-only')
assert s['cron_running'] and ['service', 'cron', 'start'] in events

s = fixture(); entry(s); s['crontab_missing'] = True
s, events = invoke(s, 'cron-only')
assert 'start entry:night' in s['crontab']
s = fixture(); entry(s); s['crontab_read_error'] = True
s['crontab'] = '* * * * * echo retained\n'
s, events = invoke(s, 'cron-only', status=1)
assert s['crontab'] == '* * * * * echo retained\n'
assert ['crontab', '-'] not in events and not changed(events)
print('public scheduling CLI boundary cases passed')
