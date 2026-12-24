mkdir -p /tmp/ndslog
touch /tmp/ndslog/vouchers.txt

cat << 'EOF' > /usr/lib/opennds/gen_vouchers.sh
#!/bin/sh
# Использование: gen_vouchers.sh [кол-во] [минут] [скачивание_кбит/с] [отдача_кбит/с]
COUNT="${1:-10}"
MINUTES="${2:-60}"
DOWN_RATE="${3:-0}"
UP_RATE="${4:-0}"
ROLL="/tmp/ndslog/vouchers.txt"

mkdir -p "$(dirname "$ROLL")"
echo "Сгенерировано кодов ($COUNT шт., сессия ${MINUTES} мин):"
echo "--------------------------------"

i=0
while [ "$i" -lt "$COUNT" ]; do
	raw=$(dd if=/dev/urandom bs=256 count=1 2>/dev/null | tr -dc '23456789abcdefghjkmnpqrstuvwxyz')
	[ "${#raw}" -lt 8 ] && continue
	p1=$(printf '%s' "$raw" | cut -c1-4)
	p2=$(printf '%s' "$raw" | cut -c5-8)
	code="${p1}-${p2}"

	echo "${code},${DOWN_RATE},${UP_RATE},0,0,${MINUTES},0" >> "$ROLL"
	echo "$code"
	i=$((i + 1))
done
EOF
chmod 744 /usr/lib/opennds/gen_vouchers.sh

# Сгенерировать первые 10 кодов по 60 минут без ограничения скорости:
/usr/lib/opennds/gen_vouchers.sh 10 60
