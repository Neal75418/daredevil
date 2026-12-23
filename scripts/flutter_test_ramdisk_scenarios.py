#!/usr/bin/python3
"""flutter_test_ramdisk.sh 的情境驗證，改那支腳本後跑（macOS，約一分鐘）。

用法：scripts/flutter_test_ramdisk_scenarios.py [--fake-only] [要驗的腳本]
  預設驗同目錄的那支。驗改壞的腳本時加 --fake-only：拿掉「主人在不在」的檢查時，
  它會收掉真的在跑的測試的磁碟

- 大部分情境用假的 hdiutil／newfs_hfs／diskutil／df（FAKE_DISK）：一直掛、卸真的磁碟會讓系統
  的磁碟服務與開著的 IDE 不停重掃，整台電腦變慢
- 真的掛磁碟的只有 REAL_CASES，一次跑一個。假指令照真的行為寫，寫得不對、或系統
  改了，只有這幾個看得出來
- 每個情境看結束碼，以及結束後有沒有留下東西：裝置、狀態目錄、flutter 行程。磁碟
  要看 hdiutil 的裝置，不能只看掛載：卸載到一半被打斷時已經不在 /Volumes，裝置還
  在、照樣佔整顆大小的記憶體。過程中也不能讓磁碟出現在桌面（掛載沒帶 nobrowse）
- 中斷（Ctrl-C、SIGTERM、SIGHUP）時做完手上的情境、收乾淨才結束
"""
import os
import pathlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time

HERE = pathlib.Path(__file__).resolve().parent
ARGS = [a for a in sys.argv[1:] if a != '--fake-only']
FAKE_ONLY = '--fake-only' in sys.argv
SCRIPT = os.path.abspath(ARGS[0]) if ARGS else str(HERE / 'flutter_test_ramdisk.sh')
ROOT = pathlib.Path(tempfile.mkdtemp(prefix='ramdisk-scenarios-'))
INT, TERM, HUP, QUIT, KILL = signal.SIGINT, signal.SIGTERM, signal.SIGHUP, signal.SIGQUIT, signal.SIGKILL
PARALLEL = 4  # 只有假的磁碟平行跑

# 比 run 的逾時久：沒被收掉的話會卡住，不會自己結束而看起來正常
LOOP = 'for i in $(seq 1 400); do sleep 0.2; done'
FLUTTERS = {
    'ok': 'echo "args:$#"; for a in "$@"; do echo "[$a]"; done; sleep 1; echo "All tests passed!"; exit 0',
    'options': 'mount | grep -F " ${TMPDIR%/tmp} "; echo "All tests passed!"',
    'red': 'echo "Some tests failed."; exit 1',
    'long': f"trap 'exit 0' TERM; echo running; {LOOP}",
    'fill': f'echo "loading x [E]"; fill; {LOOP}',
    'slowfill': f'sleep 2; fill; {LOOP}',
}
FILL_REAL = 'for i in $(seq 1 20); do dd if=/dev/zero of="$TMPDIR/f$i" bs=1m count=100 2>/dev/null; done'
FILL_FAKE = 'for i in $(seq 1 20); do echo $((i * 100)) >"$D/used"; sleep 0.05; done'

# 假的磁碟：$D/disks 底下一顆一個檔，內容是大小（MB）、卷名、掛著嗎。環境變數
# SLOW 裡的步驟做到一半會留下 $D/<步驟>.mid、停 0.6 秒，等訊號。假指令自己出錯或
# 不認得參數時記在 $D/broken：要驗的腳本把這些指令的 stderr 都丟掉，印出來看不到。
# 掛載時沒有要求不顯示的話，留下 $D/shown
FAKE_DISK = r'''
import os, pathlib, signal, sys, time
tool, args, d = pathlib.Path(sys.argv[0]).name, sys.argv[1:], pathlib.Path(os.environ['D'])
disks = d / 'disks'
def broken(kind, error, _):
    if issubclass(kind, Exception):
        (d / 'broken').write_text(f'{tool} {args}：{error!r}')
sys.excepthook = broken
def slow(step):
    if step in os.environ.get('SLOW', '').split():
        (d / f'{step}.mid').touch()
        time.sleep(0.6)
def save(dev, *fields):
    (disks / dev).write_text('\t'.join(fields))
def load():
    return [(f.name, *f.read_text().split('\t')) for f in sorted(disks.iterdir())]
def find(target):
    for dev, mb, name, mounted in load():
        if target == f'/dev/{dev}' or (mounted and target == f'/Volumes/{name}'):
            return dev, mb, name, mounted
    sys.exit(1)
op = (tool, args[0])
if op == ('hdiutil', 'info'):
    for dev, mb, name, mounted in load():
        print(f'image-path      : ram://{int(mb) * 2048}')
        print(f'/dev/{dev}\t\t' + (f'/Volumes/{name}' if mounted else ''))
elif op == ('hdiutil', 'attach'):
    # 真的會自己接管這兩個訊號，就算繼承來的是忽略：中途收到就失敗、裝置留著
    hit = []
    for s in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(s, lambda *_: hit.append(1))
    dev = next(f'disk{n}' for n in range(900, 999) if not (disks / f'disk{n}').exists())
    save(dev, str(int(args[-1].split('//')[1]) // 2048), '', '')
    slow('attach')
    if hit:
        sys.exit(1)
    print(f'/dev/{dev}          \t                               \t')
elif op == ('hdiutil', 'detach'):
    dev, mb, name, _ = find(args[1])
    save(dev, mb, name, '')
    slow('detach')
    (disks / dev).unlink()
elif op == ('diskutil', 'info'):
    _, _, name, mounted = find(args[1])
    none = 'Not applicable (no file system)'
    name = '' if name.startswith('?') else name
    print(f'   Volume Name:               {name or none}')
    print(f'   Mounted:                   {("Yes" if mounted else "No") if name else none}')
elif op == ('newfs_hfs', '-v'):
    # 卷名要掛載過一次系統才讀得到
    dev, mb, _, _ = find(args[2])
    slow('format')
    save(dev, mb, '?' + args[1], '')
elif op in (('diskutil', 'mount'), ('diskutil', 'unmount')):
    dev, mb, name, _ = find(args[-1])
    if not name:  # 沒格式化
        sys.exit(1)
    slow(args[0])
    if args[0] == 'mount' and args[1:-1] != ['nobrowse']:
        (d / 'shown').touch()
    save(dev, mb, name.lstrip('?'), 'yes' if args[0] == 'mount' else '')
elif tool == 'df':
    dev, mb, _, _ = find(args[-1])
    used = min(int(mb), int((d / 'used').read_text() or 0) if (d / 'used').exists() else 0)
    print(f'Filesystem 1M-blocks Used Available\n/dev/{dev} {mb} {used} {int(mb) - used}')
else:
    raise ValueError('不認得的參數')
'''
REAL = {'hdiutil': '/usr/bin/hdiutil', 'newfs_hfs': '/sbin/newfs_hfs', 'diskutil': '/usr/sbin/diskutil',
        'df': '/bin/df', 'mkdir': '/bin/mkdir', 'rm': '/bin/rm', 'sleep': '/bin/sleep', 'uname': '/usr/bin/uname'}
# 每個指令的步驟叫什麼：$1 是子指令
STEPS = {'hdiutil': '$1', 'newfs_hfs': 'format', 'diskutil': '$1'}

# 插在指令前面的動作；$D 是情境自己的目錄，$DISK 底下是真的或假的磁碟指令。
# STEPS 的指令每一步開始與成功時，都會留下 $D/<步驟>.start、$D/<步驟>.done
SHIMS = {
    'linux': ('uname', 'echo Linux; exit'),
    'nohdi': ('hdiutil', 'exit 1'),
    'badfmt': ('newfs_hfs', 'exit 1'),
    'badmount': ('diskutil', '[ "$1" = mount ] && exit 1'),
    'smalldf': ('df', '[ "$1" = -m ] && { echo h; echo "/dev/x 3072 3000 72 98%"; exit; }'),
    'nodf': ('df', '[ "$1" = -m ] && exit 1'),
    # 第二次 df -m（取樣的第一次）失敗
    'flakydf': ('df', 'if [ "$1" = -m ]; then n=$(cat "$D/count" 2>/dev/null || echo 0); n=$((n+1)); '
                      'echo $n > "$D/count"; [ $n -eq 2 ] && exit 1; fi'),
    # 第一次卸載失敗（裝置忙碌）
    'busydetach': ('hdiutil', '[ "$1" = detach ] && [ ! -e "$D/busy" ] && touch "$D/busy" && exit 16'),
    # flutter test 剛分出去、腳本還沒開始處理訊號（只有這時等 0.01 秒）。驗得到記下的
    # 訊號事後有處理；子行程開始執行之前那幾毫秒驗不到
    'slowstart': ('sleep', '[ "$1" = 0.01 ] && [ ! -e "$D/starting" ] && touch "$D/starting" && /bin/sleep 0.5'),
    'slowrm': ('rm', 'touch "$D/rm.start"; sleep 1'),
    # 查卷名時還是舊磁碟，查完編號就換成主人還在的那顆
    'reuseddev': ('diskutil', '[ "$1" = info ] && { "$DISK/diskutil" "$@" | '
                              'sed "s/ddtest-$LIVE_PID/ddtest-$DEAD_PID/"; exit; }'),
}
# 在終端機的背景跑（像結尾加 &），看終端機的前景有沒有被拿走。不用 bash 觀察：開了
# 工作控制的 bash 每跑一個前景指令就把終端機拿回來，看不出曾經被拿走
BACKGROUND = '''
import os, subprocess, sys, time
p = subprocess.Popen(sys.argv[1:], preexec_fn=os.setpgrp)
taken = False
while p.poll() is None:
    taken |= os.tcgetpgrp(0) != os.getpgrp()
    time.sleep(0.02)
print('終端機被搶走' if taken else '終端機沒被搶走')'''


def write(path, body, interpreter='/bin/bash'):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(f'#!{interpreter}\n{body}\n')
    path.chmod(0o755)


def set_up(d, flutter, shims, real):
    """情境目錄：bin 在 PATH 最前面，disk 是真的或假的磁碟指令"""
    (d / 'tmp').mkdir(parents=True)
    (d / 'disks').mkdir()
    for tool in (*STEPS, 'df'):
        if real:
            write(d / 'disk' / tool, f'exec {REAL[tool]} "$@"')
        else:
            write(d / 'disk' / tool, FAKE_DISK, sys.executable)
    extra = dict(SHIMS[s] for s in shims)
    if not real:
        extra['mkdir'] = 'case "$*" in */Volumes/*) exit 0 ;; esac'
    for tool in {*STEPS, 'df', *extra}:
        head = extra.get(tool, '')
        if tool in STEPS:
            write(d / 'bin' / tool, f'touch "$D/{STEPS[tool]}.start"\n{head}\n"$DISK/{tool}" "$@"; c=$?\n'
                                    f'[ $c = 0 ] && touch "$D/{STEPS[tool]}.done"; exit $c')
        else:
            write(d / 'bin' / tool, f'{head}\nexec {"$DISK/df" if tool == "df" else REAL[tool]} "$@"')
    write(d / 'bin' / 'fill', FILL_REAL if real else FILL_FAKE)
    write(d / 'bin' / 'flutter', f'echo $$ > "{d}/flutter.pid"\n' + FLUTTERS[flutter])
    write(d / 'background', BACKGROUND, sys.executable)
    # 先記下 pid 再 exec，pid 檔裡就是腳本自己的 pid
    write(d / 'launch', f'echo $$ > "{d}/script.pid"; exec "{SCRIPT}" "$@"')
    write(d / 'launch-sh', f'echo $$ > "{d}/script.pid"; exec sh "{SCRIPT}" "$@"')


def disk(d, tool, *args):
    # 自己的 session：終端機的 Ctrl-C 不會打斷正在掛或卸的 hdiutil
    return subprocess.run([str(d / 'disk' / tool), *args], capture_output=True, text=True, start_new_session=True,
                          env=dict(os.environ, D=str(d))).stdout


def default_signals():
    # 從背景跑時會繼承「忽略 SIGINT／SIGQUIT」，bash 攔不到；還原成終端機裡的樣子
    for x in (INT, QUIT, HUP, TERM):
        signal.signal(x, signal.SIG_DFL)


def ram_devices(d):
    """{裝置: 大小（MB）}"""
    found, mb = {}, None
    for line in disk(d, 'hdiutil', 'info').split('\n'):
        if line.startswith('image-path'):
            m = re.search(r': ram://(\d+)', line)
            mb = int(m.group(1)) // 2048 if m else None
        elif mb and re.match(r'/dev/disk\d+(\s|$)', line):
            # 掛著的那一行後面還有掛載點
            found[line.split()[0]] = mb
            mb = None
    return found


def volume(d, dev):
    """(卷名, 掛著嗎)；沒有格式化的卷名是 None"""
    info = dict(re.findall(r'^ *([^:\n]+): +(.*?) *$', disk(d, 'diskutil', 'info', dev), re.M))
    name = info.get('Volume Name', 'Not applicable')
    return None if name.startswith('Not applicable') else name, info.get('Mounted') == 'Yes'


def devices_left(d, size, spid, existed):
    """這個情境的腳本（pid 是 spid）留下的裝置；existed 是開始前就在的 {裝置: 大小}。
    掛到一半被打斷的沒有卷名，只能靠大小認，每個情境的大小都不同；大小剛好相同的
    可能是別人的，所以還要卷名是自己的、或沒有卷名而且之前不在（同一個編號但大小
    不同的是後來的：編號會重用）"""
    left = []
    for dev, mb in ram_devices(d).items():
        if mb == size:
            name = volume(d, dev)[0]
            if name == f'ddtest-{spid}' or (name is None and existed.get(dev) != size):
                left.append(dev)
    return left


def place(d, size, label, mounted):
    """先放一顆磁碟，回傳裝置；擺出來的樣子不對就拋例外（沒格式化成功的話，
    「不動」的情境會因為沒有卷名而一律通過）"""
    out = disk(d, 'hdiutil', 'attach', '-nomount', f'ram://{size * 2048}').split()
    if not out:
        raise RuntimeError('擺不了磁碟')
    dev = out[0]
    if label:
        disk(d, 'newfs_hfs', '-v', label, dev)
        disk(d, 'diskutil', 'mount', 'nobrowse', dev)
        if not mounted:
            disk(d, 'diskutil', 'unmount', dev)
    if volume(d, dev) != (label, mounted):
        actual = volume(d, dev)
        disk(d, 'hdiutil', 'detach', dev, '-force')
        raise RuntimeError(f'擺出來的磁碟不對：{actual}，要的是 {(label, mounted)}')
    return dev


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False


def signal_group(pid, sig):
    try:
        os.killpg(pid, sig)
        return True
    except (ProcessLookupError, PermissionError):
        return False


def wait_until(check, seconds):
    end = time.time() + seconds
    while time.time() < end:
        if check():
            return True
        time.sleep(0.05)
    return False


def dead_pid():
    p = subprocess.Popen(['/usr/bin/true'])
    p.wait()
    return p.pid


def pid_in(path):
    return int(path.read_text()) if path.exists() and path.read_text().strip() else None


RESULTS = {}
interrupted = False


def on_interrupt(*_):
    global interrupted
    first, interrupted = not interrupted, True
    if first:
        try:
            print('收到中斷：做完手上的情境、收乾淨才結束', file=sys.stderr, flush=True)
        except OSError:  # 終端機已經關掉
            pass


def scenario(name, size, flutter='ok', shims=(), real=False, **options):
    if options.get('default_size'):
        size = 2048
    d = ROOT / re.sub(r'\W+', '_', name)
    set_up(d, flutter, shims, real)
    made = {'existed': ram_devices(d)}
    problems, code, out, t0 = [], None, '', time.time()
    try:
        code, out = run(d, size, made, problems, 60 if real else 30, **options)
    except Exception as e:  # 收尾與其他情境照做
        problems.append(f'情境出錯：{e!r}')
    finally:
        clean(d, size, made)
    RESULTS[name] = (code, problems, time.time() - t0, out)


def run(d, size, made, problems, timeout, wrap='{s} {a}', args='"a b.dart" "" "x*y"', slow='', sig=None, to='group',
        when=('flutter.pid',), repeat=False, default_size=False, expect=None, before=None, says=None, silent=None,
        leaves=None):
    """sig：when 裡的檔案每出現一個就送一次的訊號，to 是收的行程；repeat 是之後一直送到結束。
    slow：假磁碟做到一半要停的步驟。
    says／silent：要印出／不能印出的字。leaves：要留下的檔（<步驟>.done 是那一步有做完）。
    before：先放一顆磁碟 (卷名, 要不要掛著, 之後應該還在不在)；卷名 None 是沒格式化。
    sig 是 KILL 時來不及收：等 leaves 那一步做完，再正常跑一次，那一次要把它收掉。
    made：建了哪些東西，給 clean 收"""
    pids = {'dead': dead_pid(), 'live': os.getpid()}
    env = dict(os.environ, PATH=f'{d}/bin:' + os.environ['PATH'], TMPDIR=str(d / 'tmp'), D=str(d),
               DISK=str(d / 'disk'), SLOW=slow, LIVE_PID=str(pids['live']), DEAD_PID=str(pids['dead']))
    env.pop('FLUTTER_TEST_RAMDISK_MB', None)
    if not default_size:
        env['FLUTTER_TEST_RAMDISK_MB'] = str(size)

    if before:
        label = before[0].format(**pids) if before[0] else None
        made['placed'] = (place(d, size + 500, label, before[1]), label)

    p = made['process'] = subprocess.Popen(
        ['/bin/bash', '-c', 'set -o pipefail; ' + wrap.format(s=f'"{d}/launch"', a=args, d=d)],
        env=env, cwd=d, start_new_session=True, preexec_fn=default_signals,
        stdin=subprocess.DEVNULL, stdout=open(d / 'out', 'wb'), stderr=subprocess.STDOUT)
    if sig:
        for ready in when:
            if not wait_until((d / ready).exists, 20):
                problems.append(f'等不到送訊號的時機（{ready}）')
            time.sleep(0.5 if ready == 'flutter.pid' else 0.2)
            if to == 'group':
                signal_group(p.pid, sig)
            else:
                os.kill(pid_in(d / f'{to}.pid'), sig)
        while repeat and signal_group(p.pid, sig):
            time.sleep(0.15)
    try:
        code = p.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        code = '卡住'

    # 管線的外層先結束時，等腳本自己收完
    spid = pid_in(d / 'script.pid')
    if code != '卡住':
        wait_until(lambda: not alive(spid), timeout)
    if sig == KILL:
        made['killed'] = spid
        wait_until((d / leaves).exists, 3)
        for state in (d / 'tmp').iterdir():  # 狀態目錄沒人會收，這裡只看磁碟
            shutil.rmtree(state)
        subprocess.run([str(d / 'launch'), 'test'], env=dict(env, SLOW=''), cwd=d, timeout=timeout,
                       stdin=subprocess.DEVNULL, stdout=open(d / 'out', 'ab'), stderr=subprocess.STDOUT)
        spid = pid_in(d / 'script.pid')
    out = (d / 'out').read_text(errors='replace')
    if code == '卡住' or (expect is not None and code != expect):
        problems.append(f'結束碼 {code}，預期 {expect}')
    if says and says not in out:
        problems.append(f'沒有印出「{says}」')
    if (d / 'broken').exists():
        problems.append('假的磁碟指令出錯：' + (d / 'broken').read_text())
    if (d / 'shown').exists():
        problems.append('磁碟會出現在桌面')
    for word in ('卸載失敗', silent):
        if word and word in out:
            problems.append(f'印出「{word}」')
    if leaves and not (d / leaves).exists():
        problems.append(f'沒有做完（{leaves}）')
    if any(devices_left(d, size, pid, made['existed']) for pid in (spid, made.get('killed', spid))):
        problems.append('留下裝置')
    if os.listdir(d / 'tmp'):
        problems.append('留下狀態目錄')
    fpid = d / 'flutter.pid'
    if fpid.exists() and not wait_until(lambda: not alive(pid_in(fpid)), 1):
        problems.append('留下 flutter')
    if before and placed_still_there(d, size, made) != before[2]:
        problems.append('原有的磁碟' + ('被收掉了' if before[2] else '沒收掉'))
    return code, out


def placed_still_there(d, size, made):
    # 裝置編號會被重用：大小與卷名也要對
    dev, label = made['placed']
    return ram_devices(d).get(dev) == size + 500 and volume(d, dev)[0] == label


def clean(d, size, made):
    """收掉這個情境自己留下的東西"""
    p = made.get('process')
    spid = pid_in(d / 'script.pid')
    if p and p.poll() is None:
        signal_group(p.pid, signal.SIGKILL)
        p.wait()
    for pid in (spid, pid_in(d / 'flutter.pid')):
        if p and pid and alive(pid):
            os.kill(pid, signal.SIGKILL)
    for pid in (spid, made.get('killed')) if p else ():
        for dev in devices_left(d, size, pid, made['existed']):
            disk(d, 'hdiutil', 'detach', dev, '-force')
    if 'placed' in made and placed_still_there(d, size, made):
        disk(d, 'hdiutil', 'detach', made['placed'][0], '-force')


# 還在準備就中斷：不該開始跑測試（印出 TMPDIR= 是要開始跑了）
PREPARING = dict(silent='TMPDIR=')
CASES = [
    # 退回原本的方式一樣是結束碼 0、什麼都沒留下
    dict(name='正常', expect=0, silent='照原本的方式跑'),
    dict(name='預設大小', default_size=True, expect=0, says='（2048 MB）'),
    dict(name='紅燈', flutter='red', expect=1),
    dict(name='非 macOS', shims=['linux'], expect=0),
    dict(name='掛不上', shims=['nohdi'], expect=0, says='掛不上記憶體磁碟，照原本的方式跑'),
    dict(name='格式化失敗', shims=['badfmt'], expect=0, says='記憶體磁碟格式化或掛載失敗，照原本的方式跑'),
    dict(name='格式化後掛不上', shims=['badmount'], expect=0, says='記憶體磁碟格式化或掛載失敗，照原本的方式跑'),
    dict(name='空間不夠', shims=['smalldf'], expect=0, says='空間不夠（可用 72 MB），照原本的方式跑'),
    dict(name='讀不到空間', shims=['nodf'], expect=0, says='空間不夠（可用 ? MB），照原本的方式跑'),
    dict(name='寫滿後卡住', flutter='fill', expect=75),
    dict(name='取樣失敗一次後寫滿', flutter='slowfill', shims=['flakydf'], expect=75),
    dict(name='Ctrl-C', flutter='long', sig=INT, expect=130),
    dict(name='Ctrl-C 連按', flutter='long', sig=INT, repeat=True, expect=130),
    dict(name='SIGTERM 給腳本', flutter='long', sig=TERM, to='script', expect=143),
    dict(name='SIGHUP', flutter='long', sig=HUP, to='script', expect=129),
    dict(name='Ctrl-反斜線', flutter='long', sig=QUIT, to='script', expect=131),
    dict(name='掛載途中 Ctrl-C', slow='attach', sig=INT, when=['attach.mid'], expect=130, leaves='attach.done',
         **PREPARING),
    # 這兩個外層的 bash 會先結束，不看結束碼
    dict(name='掛載途中 SIGTERM 給整組', slow='attach', sig=TERM, when=['attach.mid'], leaves='attach.done',
         **PREPARING),
    dict(name='掛載途中關掉終端機', slow='attach', sig=HUP, when=['attach.mid'], leaves='attach.done', **PREPARING),
    dict(name='格式化途中 Ctrl-C', slow='format', sig=INT, when=['format.mid'], expect=130, leaves='format.done',
         **PREPARING),
    dict(name='格式化後掛載途中 Ctrl-C', slow='mount', sig=INT, when=['mount.mid'], expect=130, leaves='mount.done',
         **PREPARING),
    dict(name='格式化途中 kill -9、再跑一次', slow='format', sig=KILL, to='script', when=['format.mid'], expect=137,
         leaves='mount.done'),
    dict(name='剛啟動時 Ctrl-C', flutter='long', shims=['slowstart'], sig=INT, when=['starting'], expect=130),
    dict(name='卸載到一半再按 Ctrl-C', flutter='long', slow='detach', sig=INT, when=['flutter.pid', 'detach.mid'],
         expect=130),
    dict(name='刪狀態目錄時再按 Ctrl-C', flutter='long', shims=['slowrm'], sig=INT, when=['flutter.pid', 'rm.start'],
         expect=130),
    dict(name='格式化失敗、退回途中連按 Ctrl-C', shims=['badfmt'], slow='detach', sig=INT, when=['detach.mid'],
         repeat=True, expect=130),
    dict(name='第一次卸載失敗', shims=['busydetach'], expect=0),
    dict(name='格式化失敗、第一次卸載也失敗時 Ctrl-C', shims=['badfmt', 'busydetach'], sig=INT, when=['busy'],
         expect=130),
    dict(name='在終端機的背景跑、第一次卸載失敗', shims=['busydetach'],
         wrap='script -q /dev/null {d}/background {s} {a}', says='終端機沒被搶走'),
    dict(name='接 tee 時 Ctrl-C', flutter='long', wrap='{s} {a} 2>&1 | tee {d}/log', sig=INT),
    dict(name='接 cat 時 SIGHUP', flutter='long', wrap='{s} {a} 2>&1 | cat', sig=HUP),
    dict(name='接 head -1', wrap='{s} {a} 2>&1 | head -1'),
    dict(name='接 grep -m1', wrap='{s} {a} 2>&1 | grep -m1 TMPDIR'),
    dict(name='用 sh 執行', wrap='{d}/launch-sh {a}', expect=0),
    dict(name='用 sh 執行、寫滿', wrap='{d}/launch-sh {a}', flutter='fill', expect=75),
    dict(name='收掉：主人不在、已卸載', before=('ddtest-{dead}', False, False), expect=0),
    dict(name='收掉：主人不在、還掛著', before=('ddtest-{dead}', True, False), expect=0),
    dict(name='不動：主人還在', before=('ddtest-{live}', False, True), expect=0),
    dict(name='不動：沒有卷名', before=(None, False, True), expect=0),
    dict(name='不動：卷名後面不是數字', before=('ddtest-notes', False, True), expect=0),
    dict(name='不動：卷名只有數字', before=('{dead}', False, True), expect=0),
    dict(name='不動：編號換成主人還在的', before=('ddtest-{live}', True, True), shims=['reuseddev'], expect=0),
]
REAL_CASES = [
    dict(name='真的磁碟：正常', real=True, expect=0, silent='照原本的方式跑'),
    dict(name='真的磁碟：不出現在桌面', real=True, flutter='options', expect=0, says='nobrowse'),
    dict(name='真的磁碟：掛載途中 SIGTERM 給整組', real=True, sig=TERM, when=['attach.start'], leaves='attach.done',
         **PREPARING),
    dict(name='真的磁碟：寫滿', real=True, flutter='fill', expect=75),
    dict(name='真的磁碟：收掉主人不在、已卸載的', real=True, before=('ddtest-{dead}', False, False), expect=0),
]


def main():
    for x in (INT, TERM, HUP):
        signal.signal(x, on_interrupt)
    # 1100～1345 與 +500 的 1600～1845：避開 1024、1536、2048 這些真的在跑的測試常用的大小
    base = 1100 + os.getpid() % 200
    cases = CASES + ([] if FAKE_ONLY else REAL_CASES)
    for i, c in enumerate(cases):
        c['size'] = base + i
    todo = list(CASES)
    lock = threading.Lock()

    def worker():
        while True:
            with lock:
                if not todo or interrupted:
                    return
                c = todo.pop(0)
            scenario(**c)

    threads = [threading.Thread(target=worker) for _ in range(PARALLEL)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    for c in cases[len(CASES):]:
        if not interrupted:
            scenario(**c)

    bad = 0
    for c in cases:
        if c['name'] not in RESULTS:
            bad += 1
            print(f"✗ {c['name']}：情境沒跑完")
            continue
        code, problems, took, out = RESULTS[c['name']]
        if c['name'] in ('正常', '用 sh 執行', '非 macOS', '讀不到空間', '真的磁碟：正常'):
            if 'args:4\n[test]\n[a b.dart]\n[]\n[x*y]\n' not in out:
                problems.append('參數沒有原樣傳到')
        bad += bool(problems)
        print(f"{'✗' if problems else '✓'} {c['name']}：結束碼 {code}，{took:.1f} 秒"
              + (f"，{'、'.join(problems)}" if problems else ''))
    print(f'{len(cases)} 個情境，不符 {bad} 個')
    shutil.rmtree(ROOT)
    sys.exit(130 if interrupted else 1 if bad else 0)


if __name__ == '__main__':
    main()
