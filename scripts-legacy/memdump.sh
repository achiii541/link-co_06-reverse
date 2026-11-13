#!/system/bin/sh
PID=$(pidof com.lynkco.customer)
OUT=/sdcard/memdump
mkdir -p $OUT
rm -f $OUT/*.bin
n=0
grep -E "^[0-9a-f]+-[0-9a-f]+ r" /proc/$PID/maps | while IFS= read -r line; do
  f1=$(echo "$line" | cut -d' ' -f1)
  start=$(echo $f1 | cut -d- -f1)
  end=$(echo $f1 | cut -d- -f2)
  s=$((16#$start)); e=$((16#$end)); sz=$((e-s))
  [ $sz -le 0 ] && continue
  if [ $sz -le 33554432 ]; then
    dd if=/proc/$PID/mem of=$OUT/seg$(printf %04d $n)_$start.bin bs=4M iflag=skip_bytes,count_bytes skip=$s count=$sz 2>/dev/null
  else
    off=0
    while [ $off -lt $sz ]; do
      chunk=$((sz-off)); [ $chunk -gt 33554432 ] && chunk=33554432
      dd if=/proc/$PID/mem of=$OUT/seg$(printf %04d $n)_$(printf %x $((s+off))).bin bs=4M iflag=skip_bytes,count_bytes skip=$((s+off)) count=$chunk 2>/dev/null
      off=$((off+chunk)); n=$((n+1))
    done
  fi
  n=$((n+1))
done
echo DUMP_DONE
du -sh $OUT
ls $OUT | wc -l
