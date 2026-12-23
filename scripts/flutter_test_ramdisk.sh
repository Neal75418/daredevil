#!/usr/bin/env bash
# 跑 flutter test，暫存目錄放在記憶體磁碟。
#
# flutter test 替每個測試檔在 $TMPDIR 寫編譯結果（每檔約 170 MB），寫完就刪；
# 整套跑一次是上百 GB 的 SSD 寫入。這支腳本掛一顆記憶體磁碟、把 TMPDIR 指
# 過去再跑，跑完卸載。
#
# 用法：scripts/flutter_test_ramdisk.sh [flutter test 的參數…]
#   參數原樣傳給 flutter test；stdout 是 flutter test 的，這支腳本自己的訊息
#   只寫 stderr。
#
# 結束碼：flutter test 的結束碼，另有三種由這支腳本給
#   2         FLUTTER_TEST_RAMDISK_MB 不合法
#   75        記憶體磁碟快寫滿、中途收掉：測試結果不能用
#   128+訊號  這支腳本被訊號終止
#   只有 flutter test 自己收到 SIGTERM 時，它會以 0 結束：判定通過要連最後
#   一行 All tests passed! 一起看
#
# - 每次執行掛自己的一顆（/Volumes/ddtest-<pid>），同時跑幾個互不共用。不會出現
#   在桌面與 Finder，要看有哪些用 mount
# - 掛上那一刻就佔整顆大小的記憶體，跟用了多少無關，所以跑完就卸載、不常駐
# - 不是 macOS、掛不上或空間不夠時，照原本的方式跑（暫存檔寫在原本的 TMPDIR）
# - 掛載、格式化、卸載途中按 Ctrl-C，會等那一步做完才結束：中途打斷會留下裝置
# - 磁碟寫滿時 flutter test 可能印出錯誤後不結束，而且空間會退回來、事後看
#   不出曾經寫滿，所以在寫滿之前（剩餘空間低於保留量）就收掉。大小預設
#   2048 MB，結束時會印這次的暫存檔尖峰
# - 被強制終止（kill -9）來不及卸載時，下一次執行會把主人已經不在的磁碟收掉，
#   包含已經卸載、裝置還在的（一樣佔記憶體，/Volumes 看不到）。讀不到卷名的
#   不會動：可能是別人的，或另一個執行還在準備的
#   手動收：hdiutil info 找 ram:// 的裝置，diskutil info 看卷名裡的 pid 已經
#   不在，再 hdiutil detach /dev/disk<n> -force
set -euo pipefail

tag='[flutter_test_ramdisk]'
vol_prefix='ddtest-'
size_mb="${FLUTTER_TEST_RAMDISK_MB:-2048}"
reserve_mb=512
min_size_mb=1024
exit_disk_full=75

if [[ "$(uname -s)" != Darwin ]]; then
  exec flutter test "$@"
fi

if ! [[ "$size_mb" =~ ^[1-9][0-9]*$ ]] || ((size_mb < min_size_mb)); then
  echo "$tag FLUTTER_TEST_RAMDISK_MB 要是 $min_size_mb 以上的整數（MB）：$size_mb" >&2
  exit 2
fi

dev=''
state_dir=''
sampler=''
child=''
signal_code=''
# 有值時收到訊號只記下、不處理：正在準備磁碟，或 flutter test 還沒啟動好
hold=''
# flutter test 的結束碼；空的代表還沒跑完這支腳本就停了
result=''

# 在自己的行程群組裡跑，收不到送給整組的訊號（Ctrl-C、關掉終端機）：掛載、
# 格式化、卸載到一半被打斷都會留下裝置。只忽略訊號不夠，hdiutil attach 會自己
# 接管 SIGTERM 與 SIGHUP。stderr 不能是終端機：set -m 之後 bash 會用它把終端機的
# 前景拿走，這支腳本在背景跑時，原本的 shell 會讀不到輸入而結束
apart() {
  (
    trap '' HUP INT QUIT PIPE TERM
    set -m
    "$@" </dev/null &
    wait "$!"
  ) 2>/dev/null
}

detach() {
  apart hdiutil detach "$1" -force >/dev/null
}

release() {
  if [[ -n "$dev" ]]; then
    # 裝置正在忙時會失敗，等一下再試一次
    detach "$dev" || { apart sleep 1 && detach "$dev"; } ||
      echo "$tag 卸載失敗，請手動執行：hdiutil detach $dev -force" >&2
    dev=''
  fi
  if [[ -n "$state_dir" ]]; then
    rm -rf "$state_dir"
    state_dir=''
  fi
}

fall_back() {
  local reason="$1"
  shift
  release
  # 先還原再看：反過來的話，兩行之間收到的訊號會不見
  trap - EXIT HUP INT PIPE QUIT TERM
  [[ -z "$signal_code" ]] || exit "$signal_code"
  echo "$tag ${reason}，照原本的方式跑 flutter test" >&2
  exec flutter test "$@"
}

finish() {
  local code=$? peak='?' full=''
  trap - EXIT
  # 收尾途中不能被打斷，否則磁碟會留著：再按一次 Ctrl-C，或輸出接的管線
  # 已經關掉（SIGPIPE）
  trap '' HUP INT QUIT PIPE TERM
  set +e

  if [[ -n "$result" ]]; then
    code=$result
  else
    # 還沒拿到 flutter test 的結束碼就停了：bash 3.2 這時的 $? 可能是 0，
    # 不能當成測試通過；測試還在跑的話先收掉
    ((code != 0)) || code=1
    if [[ -n "$child" ]]; then
      kill -TERM "$child" 2>/dev/null
      for _ in {1..100}; do
        kill -0 "$child" 2>/dev/null || break
        sleep 0.1
      done
      kill -KILL "$child" 2>/dev/null
    fi
  fi
  if [[ -n "$sampler" ]]; then
    kill "$sampler" 2>/dev/null
    wait "$sampler" 2>/dev/null
    peak="$(cat "$state_dir/peak_mb" 2>/dev/null || echo '?')"
    [[ ! -e "$state_dir/full" ]] || full=1
  fi

  # 先卸載再印訊息
  release
  [[ -z "$sampler" ]] || echo "$tag 暫存檔尖峰約 $peak MB／$size_mb MB" >&2
  if [[ -n "$full" ]]; then
    code=$exit_disk_full
    echo "$tag 記憶體磁碟剩不到 $reserve_mb MB，中途收掉：這次的測試結果不能用，用 FLUTTER_TEST_RAMDISK_MB 加大再跑" >&2
  fi
  exit "${signal_code:-$code}"
}

on_signal() {
  signal_code=$((128 + $1))
  [[ -z "$hold" ]] || return 0
  [[ -n "$child" ]] || exit "$signal_code"
  kill -TERM "$child" 2>/dev/null || true
}

trap finish EXIT
trap 'on_signal 1' HUP
trap 'on_signal 2' INT
trap 'on_signal 3' QUIT
trap 'exit 141' PIPE
trap 'on_signal 15' TERM

ram_devices() {
  hdiutil info 2>/dev/null | awk '
    /^image-path/ { ram = ($3 ~ /^ram:/) }
    ram && $1 ~ /^\/dev\/disk[0-9]+$/ { print $1; ram = 0 }'
}

# 收掉主人已經不在的磁碟。先掛回來、再用名稱卸載，不用裝置名稱：另一個執行
# 可能剛收掉同一顆，編號已經換成它新掛的那顆
for candidate in $(ram_devices); do
  name="$(diskutil info "$candidate" 2>/dev/null |
    awk -F': *' '/^ *Volume Name:/ {print $2}')" || name=''
  [[ "$name" == "$vol_prefix"* ]] || continue
  owner="${name#"$vol_prefix"}"
  [[ "$owner" =~ ^[0-9]+$ ]] || continue
  if [[ "$owner" == "$$" ]] || ! kill -0 "$owner" 2>/dev/null; then
    diskutil mount nobrowse "$candidate" >/dev/null 2>&1 || true
    hdiutil detach "/Volumes/$name" -force >/dev/null 2>&1 || true
  fi
done

hold=1
# 要給完整的樣板：macOS 的 mktemp -d 不看 TMPDIR
state_dir="$(mktemp -d "${TMPDIR:-/tmp}/ddtest-state.XXXXXX")" || fall_back '建不了狀態目錄' "$@"
# 先寫檔、再用內建的 read 讀出裝置：接 awk 的話，awk 會被整組的訊號打斷，
# 裝置已經掛上卻拿不到名稱
apart hdiutil attach -nomount "ram://$((size_mb * 2048))" \
  >"$state_dir/attach" || true
read -r dev _ <"$state_dir/attach" || true
[[ "$dev" == /dev/disk* ]] || {
  dev=''
  fall_back '掛不上記憶體磁碟' "$@"
}

mount_point="/Volumes/$vol_prefix$$"
# 不用 diskutil erasevolume：它格式化完會自己掛上，圖示會出現在桌面。兩步放在同
# 一個 apart：這支腳本在中間被 kill -9 時還是會掛上。沒有掛載過的讀不到卷名，下
# 一次執行不會收
format_and_mount() {
  newfs_hfs -v "$vol_prefix$$" "$dev" && diskutil mount nobrowse "$dev"
}
apart format_and_mount >/dev/null || fall_back '記憶體磁碟格式化或掛載失敗' "$@"
# 同名的掛載點已經被佔用時系統會改掛到別的名字：確認這個路徑真的是這顆
[[ "$(df "$mount_point" 2>/dev/null | awk 'NR==2 {print $1}')" == "$dev" ]] ||
  fall_back '記憶體磁碟沒有掛在預期的位置' "$@"
mkdir -p "$mount_point/tmp" || fall_back '記憶體磁碟無法寫入' "$@"

avail_mb="$(df -m "$mount_point" 2>/dev/null | awk 'NR==2 {print $4}')" || avail_mb=''
if ! [[ "$avail_mb" =~ ^[0-9]+$ ]] || ((avail_mb < size_mb * 9 / 10)); then
  fall_back "記憶體磁碟空間不夠（可用 ${avail_mb:-?} MB）" "$@"
fi

[[ -z "$signal_code" ]] || exit "$signal_code"
echo "$tag TMPDIR=$mount_point/tmp（$size_mb MB）" >&2
(
  : >"$state_dir/started"
  export TMPDIR="$mount_point/tmp"
  exec flutter test "$@"
) &
child=$!
# 子行程剛分出來時還帶著這支腳本的 trap，那時送的 TERM 會不見：等它開始執行
# 才處理記下的訊號
until
  sleep 0.01
  [[ -e "$state_dir/started" ]] || ! kill -0 "$child" 2>/dev/null
do :; done
hold=''
[[ -z "$signal_code" ]] || kill -TERM "$child" 2>/dev/null || true

# 每半秒看一次用量：記下最大值（暫存檔寫完就刪，結束時量不到），剩餘空間
# 低於保留量就收掉 flutter test，十秒後還在就強制終止
(
  peak=0
  while kill -0 "$child" 2>/dev/null; do
    usage="$(df -m "$mount_point" 2>/dev/null | awk 'NR==2 {print $3, $4}')" || usage=''
    # 偶爾讀不到就下一次再看，不能從此不看
    if ! [[ "$usage" =~ ^[0-9]+\ [0-9]+$ ]]; then
      sleep 0.5
      continue
    fi
    used="${usage% *}"
    avail="${usage#* }"
    if ((used > peak)); then
      peak=$used
      echo "$peak" >"$state_dir/peak_mb"
    fi
    if ((avail < reserve_mb)); then
      touch "$state_dir/full"
      kill -TERM "$child" 2>/dev/null || true
      sleep 10
      kill -KILL "$child" 2>/dev/null || true
      break
    fi
    sleep 0.5
  done
) &
sampler=$!

set +e
wait "$child"
code=$?
# 收到訊號時 wait 會先返回：等 flutter test 真的結束再卸載
while kill -0 "$child" 2>/dev/null; do
  wait "$child"
  code=$?
done
result=$code
exit "$code"
