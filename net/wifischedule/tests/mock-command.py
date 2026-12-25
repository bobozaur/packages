#!/usr/bin/python3
"""External command doubles for the public CLI in an isolated test filesystem."""
import json
from pathlib import Path
import sys

root = Path('/state')
state = json.loads((root / 'state.json').read_text())
command = Path(sys.argv[0]).name
args = sys.argv[1:]
with (root / 'events.jsonl').open('a') as stream:
    stream.write(json.dumps([command, *args]) + '\n')

if command == 'uci':
    if args[0] == '-N':
        args = args[1:]
    if args[0] == '-c':
        assert args[2:4] == ['-C', args[1]]
        saved = Path(args[1]) / args[5].split('.')[0]
        state = json.loads(saved.read_text())
        args = [args[4], args[5].replace(saved.name, 'wifi_schedule', 1)]
    if args[0] == '-X':
        args = args[1:]
    if args[0] == 'export':
        print(json.dumps({key: state[key] for key in ('config', 'entries')}, sort_keys=True))
    elif args[0] == 'get':
        value = state['config'].get(args[1])
        if value is None:
            sys.exit(1)
        print(value)
    elif args[0] == 'show':
        if args[1] == 'wifi_schedule':
            for name in state['entries']:
                print(f'wifi_schedule.{name}=entry')
                for opt, value in state['config'].items():
                    if opt.startswith(f'wifi_schedule.{name}.'):
                        print(f"{opt}='{value}'")
        elif args[1] == 'wireless':
            print('wireless.radio0=wifi-device\nwireless.radio1=wifi-device')
    elif args[0] == 'set':
        key, value = args[1].split('=', 1)
        state['config'][key] = value
    elif args[0] != 'commit':
        raise AssertionError(args)
    if args[0] in ('export', 'show') and 'replace_after_read' in state:
        replacement = state.pop('replace_after_read')
        for key in ('config', 'entries'):
            state[key] = replacement[key]
        (root / 'state.json').write_text(json.dumps(state))
elif command == 'date':
    assert args == ['+%w %H:%M'], args
    print(state['now'])
elif command == 'crontab':
    if args == ['-l']:
        if state.get('crontab_read_error'):
            sys.exit(1)
        try:
            print(Path('/etc/crontabs/root').read_text(), end='')
        except FileNotFoundError:
            sys.exit(1)
    else:
        assert args == ['-'], args
        if state.get('crontab_write_error'):
            sys.exit(1)
        state['crontab'] = sys.stdin.read()
        Path('/etc/crontabs/root').write_text(state['crontab'])
        state.pop('crontab_missing', None)
elif command == 'ucode':
    assert args == ['/usr/share/wifischedule/stations.uc', ''], args
    if state.get('stations_error'):
        sys.exit(1)
    if state['clients']:
        print('wlan0: ' + ' '.join(state['clients']))
elif command == 'lock':
    if args[0] != '-u' and state.get('lock_failure'):
        sys.exit(1)
elif command == 'wifischedule-rfkill':
    assert args in (['0'], ['1']), args
    for radio in ('radio0', 'radio1'):
        state['config'][f'wireless.{radio}.disabled'] = args[0]
elif command == 'ubus':
    assert args == ['call', 'network.wireless', 'reload'], args
    if state.get('wifi_failure'):
        sys.exit(7)
elif command == 'service':
    assert args[0] == 'cron', args
    if args[1] == 'running':
        sys.exit(0 if state.get('cron_running', True) else 1)
    assert not state.get('cron_context'), 'a scheduled job must not replace its cron owner'
    assert args[1] == 'start', args
    state['cron_running'] = True
elif command != 'logger':
    raise AssertionError(command)

# Read-only commands must not overwrite concurrent crontab pipeline updates.
if (command == 'uci' and args[0] == 'set') or (command == 'crontab' and args == ['-']) or command in ('service', 'wifischedule-rfkill'):
    (root / 'state.json').write_text(json.dumps(state))
if command == 'wifischedule-rfkill':
    sys.exit(state.get('publication_status', 0))
