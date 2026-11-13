#!/system/bin/sh
echo "--- as root ---"
ls -la /data/data/com.lynkco.customer/files/mmkv/MOD_LOGIN
wc -c < /data/data/com.lynkco.customer/files/mmkv/MOD_LOGIN
echo "--- as app uid 10236 ---"
su 10236 -c 'ls -la /data/data/com.lynkco.customer/files/mmkv/MOD_LOGIN'
su 10236 -c 'cat /data/data/com.lynkco.customer/files/mmkv/MOD_LOGIN | wc -c'
echo "--- as app uid, head bytes ---"
su 10236 -c 'head -c 64 /data/data/com.lynkco.customer/files/mmkv/MOD_LOGIN'
echo ""
echo "--- dmesg/denial check ---"
dmesg | grep -i "avc.*denied" | tail -3
