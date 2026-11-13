#!/system/bin/sh
PID=$(pidof com.lynkco.customer)
OUT=/sdcard/memdump
mkdir -p $OUT
n=0
grep "^r" /proc/$PID/maps | head -6 | while IFS= read -r line; do
  f1=$(echo "$line" | cut -d' ' -f1)
  echo "REGION: [$f1] from line: [$line]"
  start=$(echo $f1 | cut -d- -f1)
  end=$(echo $f1 | cut -d- -f2)
  echo "s=$start e=$end"
  s=$((16#$start)); e=$((16#$end)); sz=$((e-s))
  echo "sz=$sz"
  dd if=/proc/$PID/mem of=$OUT/dbg$n.bin bs=4096 iflag=skip_bytes,count_bytes skip=$s count=$sz
  echo "dd exit: $?"
  ls -la $OUT/dbg$n.bin
  n=$((n+1))
done
