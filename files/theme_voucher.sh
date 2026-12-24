#!/bin/sh
# Lightweight Telegram Bot with Inline Buttons for openNDS vouchers (OpenWrt / BusyBox ash)

CONF_FILE="/etc/opennds/tg_bot.conf"
[ -f "$CONF_FILE" ] && . "$CONF_FILE"

BOT_TOKEN="${BOT_TOKEN:-}"
ADMIN_CHAT_ID="${ADMIN_CHAT_ID:-}"
VOUCHER_ROLL="${VOUCHER_ROLL:-/tmp/ndslog/vouchers.txt}"
LOCK_DIR="/tmp/ndslog/.vouchers.lock"
OFFSET_FILE="/tmp/ndslog/.tg_offset"
STATE_FILE="/tmp/ndslog/.tg_state"
PAGE_SIZE=10

if [ -z "$BOT_TOKEN" ] || [ -z "$ADMIN_CHAT_ID" ]; then
	logger -t tg_voucher_bot "BOT_TOKEN or ADMIN_CHAT_ID not set in $CONF_FILE"
	exit 1
fi

API_URL="https://api.telegram.org/bot${BOT_TOKEN}"
REPLY_KB='{"keyboard":[[{"text":"📋 Коды"},{"text":"⚡ Создать коды"}],[{"text":"➕ Свой код"},{"text":"🏠 Меню"}]],"resize_keyboard":true}'

mkdir -p "$(dirname "$VOUCHER_ROLL")" "$(dirname "$LOCK_DIR")"
[ -f "$VOUCHER_ROLL" ] || : > "$VOUCHER_ROLL"

lock_acquire() {
	tries=0
	while ! mkdir "$LOCK_DIR" 2>/dev/null; do
		tries=$((tries + 1))
		if [ "$tries" -ge 50 ]; then
			rm -rf "$LOCK_DIR"
			mkdir "$LOCK_DIR" 2>/dev/null && break
		fi
		sleep 1 2>/dev/null || true
	done
}

lock_release() {
	rmdir "$LOCK_DIR" 2>/dev/null || rm -rf "$LOCK_DIR"
}

state_set() {
	printf '%s\n' "$1" > "$STATE_FILE"
}

state_get() {
	[ -f "$STATE_FILE" ] && cat "$STATE_FILE" 2>/dev/null
}

state_clear() {
	rm -f "$STATE_FILE"
}

is_uint() {
	case "$1" in
		''|*[!0-9]*) return 1 ;;
		*) return 0 ;;
	esac
}

norm_code() {
	printf '%s' "$1" | tr -d ' \t\r\n' | tr 'A-Z' 'a-z'
}

is_valid_code() {
	printf '%s' "$1" | grep -Eq '^[a-z0-9-]{4,24}$'
}

fmt_speed() {
	dr="${1:-0}"
	ur="${2:-0}"
	if [ "$dr" = "0" ] && [ "$ur" = "0" ]; then
		printf 'без лимита'
	else
		printf '↓%s ↑%s кбит/с' "$dr" "$ur"
	fi
}

fmt_time() {
	m="${1:-0}"
	if [ "$m" = "0" ]; then
		printf 'без лимита'
	elif [ "$m" -ge 60 ] && [ $((m % 60)) -eq 0 ]; then
		printf '%s ч' "$((m / 60))"
	else
		printf '%s мин' "$m"
	fi
}

count_active() {
	cnt=0
	if [ -f "$VOUCHER_ROLL" ]; then
		while IFS=',' read -r v_code _dr _ur _dq _uq _sess v_used || [ -n "$v_code" ]; do
			c=$(norm_code "$v_code")
			case "$c" in ""|\#*) continue ;; esac
			v_used_c=$(printf '%s' "$v_used" | tr -d ' \t\r')
			[ -n "$v_used_c" ] && [ "$v_used_c" != "0" ] && continue
			cnt=$((cnt + 1))
		done < "$VOUCHER_ROLL"
	fi
	printf '%s' "$cnt"
}

code_exists() {
	target="$1"
	[ -f "$VOUCHER_ROLL" ] || return 1
	while IFS=',' read -r v_code _rest || [ -n "$v_code" ]; do
		c=$(norm_code "$v_code")
		[ "$c" = "$target" ] && return 0
	done < "$VOUCHER_ROLL"
	return 1
}

get_code_info() {
	target="$1"
	G_DR="0"; G_UR="0"; G_DQ="0"; G_UQ="0"; G_SESS="0"; G_FOUND="0"
	[ -f "$VOUCHER_ROLL" ] || return 1
	while IFS=',' read -r v_code v_dr v_ur v_dq v_uq v_sess v_used || [ -n "$v_code" ]; do
		c=$(norm_code "$v_code")
		if [ "$c" = "$target" ]; then
			v_used_c=$(printf '%s' "$v_used" | tr -d ' \t\r')
			[ -n "$v_used_c" ] && [ "$v_used_c" != "0" ] && return 1
			G_DR="${v_dr:-0}"
			G_UR="${v_ur:-0}"
			G_DQ="${v_dq:-0}"
			G_UQ="${v_uq:-0}"
			G_SESS="${v_sess:-0}"
			G_FOUND="1"
			return 0
		fi
	done < "$VOUCHER_ROLL"
	return 1
}

send_msg() {
	chat="$1"
	msg="$2"
	markup="${3:-}"

	if [ -n "$markup" ]; then
		curl -sS --connect-timeout 10 --max-time 20 \
			-X POST "${API_URL}/sendMessage" \
			--data-urlencode "chat_id=${chat}" \
			--data-urlencode "text=${msg}" \
			-d "parse_mode=HTML" \
			--data-urlencode "reply_markup=${markup}" >/dev/null 2>&1
	else
		curl -sS --connect-timeout 10 --max-time 20 \
			-X POST "${API_URL}/sendMessage" \
			--data-urlencode "chat_id=${chat}" \
			--data-urlencode "text=${msg}" \
			-d "parse_mode=HTML" >/dev/null 2>&1
	fi
}

edit_msg() {
	chat="$1"
	mid="$2"
	msg="$3"
	markup="${4:-}"

	if [ -z "$mid" ]; then
		send_msg "$chat" "$msg" "$markup"
		return
	fi

	if [ -n "$markup" ]; then
		curl -sS --connect-timeout 10 --max-time 20 \
			-X POST "${API_URL}/editMessageText" \
			--data-urlencode "chat_id=${chat}" \
			--data-urlencode "message_id=${mid}" \
			--data-urlencode "text=${msg}" \
			-d "parse_mode=HTML" \
			--data-urlencode "reply_markup=${markup}" >/dev/null 2>&1
	else
		curl -sS --connect-timeout 10 --max-time 20 \
			-X POST "${API_URL}/editMessageText" \
			--data-urlencode "chat_id=${chat}" \
			--data-urlencode "message_id=${mid}" \
			--data-urlencode "text=${msg}" \
			-d "parse_mode=HTML" >/dev/null 2>&1
	fi
}

answer_cb() {
	cbid="$1"
	note="${2:-}"
	[ -z "$cbid" ] && return
	if [ -n "$note" ]; then
		curl -sS --connect-timeout 5 --max-time 10 \
			-X POST "${API_URL}/answerCallbackQuery" \
			--data-urlencode "callback_query_id=${cbid}" \
			--data-urlencode "text=${note}" >/dev/null 2>&1
	else
		curl -sS --connect-timeout 5 --max-time 10 \
			-X POST "${API_URL}/answerCallbackQuery" \
			--data-urlencode "callback_query_id=${cbid}" >/dev/null 2>&1
	fi
}

# ===== UI VIEWS =====

show_main_menu() {
	chat="$1"
	mid="${2:-}"
	lock_acquire
	cnt=$(count_active)
	lock_release

	msg="<b>Управление Wi-Fi кодами</b>
Активных кодов: <b>${cnt}</b>

Выберите действие:"
	kb='{"inline_keyboard":[[{"text":"📋 Список кодов","callback_data":"list:0"},{"text":"⚡ Создать коды","callback_data":"gen_menu"}],[{"text":"➕ Добавить свой код","callback_data":"add_start"}],[{"text":"🗑 Удалить все коды","callback_data":"clear_ask"}]]}'
	edit_msg "$chat" "$mid" "$msg" "$kb"
}

show_list() {
	chat="$1"
	page="${2:-0}"
	mid="${3:-}"
	is_uint "$page" || page=0

	lock_acquire
	total=$(count_active)

	if [ "$total" -eq 0 ]; then
		lock_release
		msg="<b>Активных кодов нет</b>

Создайте случайные коды или добавьте свой."
		kb='{"inline_keyboard":[[{"text":"⚡ Создать коды","callback_data":"gen_menu"},{"text":"➕ Свой код","callback_data":"add_start"}],[{"text":"🏠 Меню","callback_data":"menu"}]]}'
		edit_msg "$chat" "$mid" "$msg" "$kb"
		return
	fi

	pages=$(( (total + PAGE_SIZE - 1) / PAGE_SIZE ))
	[ "$page" -ge "$pages" ] && page=$((pages - 1))
	start_idx=$((page * PAGE_SIZE))
	end_idx=$((start_idx + PAGE_SIZE))

	list_text=""
	btn_rows=""
	row_buf=""
	row_cnt=0
	idx=0

	while IFS=',' read -r v_code v_dr v_ur v_dq v_uq v_sess v_used || [ -n "$v_code" ]; do
		c=$(norm_code "$v_code")
		case "$c" in ""|\#*) continue ;; esac
		v_used_c=$(printf '%s' "$v_used" | tr -d ' \t\r')
		[ -n "$v_used_c" ] && [ "$v_used_c" != "0" ] && continue

		if [ "$idx" -ge "$start_idx" ] && [ "$idx" -lt "$end_idx" ]; then
			t_str=$(fmt_time "${v_sess:-0}")
			s_str=$(fmt_speed "${v_dr:-0}" "${v_ur:-0}")
			line="• <code>${c}</code> — ${t_str} | ${s_str}"
			if [ -z "$list_text" ]; then
				list_text="$line"
			else
				list_text="${list_text}
${line}"
			fi

			btn="{\"text\":\"✏️ ${c}\",\"callback_data\":\"code:${c}:${page}\"}"
			if [ "$row_cnt" -eq 0 ]; then
				row_buf="$btn"
				row_cnt=1
			else
				row_buf="${row_buf},${btn}"
				if [ -z "$btn_rows" ]; then
					btn_rows="[${row_buf}]"
				else
					btn_rows="${btn_rows},[${row_buf}]"
				fi
				row_buf=""
				row_cnt=0
			fi
		fi
		idx=$((idx + 1))
	done < "$VOUCHER_ROLL"
	lock_release

	if [ "$row_cnt" -eq 1 ]; then
		if [ -z "$btn_rows" ]; then
			btn_rows="[${row_buf}]"
		else
			btn_rows="${btn_rows},[${row_buf}]"
		fi
	fi

	nav_row=""
	if [ "$pages" -gt 1 ]; then
		nav_btns=""
		if [ "$page" -gt 0 ]; then
			prev_p=$((page - 1))
			nav_btns="{\"text\":\"⬅️ Назад\",\"callback_data\":\"list:${prev_p}\"}"
		fi
		page_lbl="{\"text\":\"$((page + 1))/${pages}\",\"callback_data\":\"noop\"}"
		if [ -n "$nav_btns" ]; then
			nav_btns="${nav_btns},${page_lbl}"
		else
			nav_btns="$page_lbl"
		fi
		if [ "$((page + 1))" -lt "$pages" ]; then
			next_p=$((page + 1))
			nav_btns="${nav_btns},{\"text\":\"Вперёд ➡️\",\"callback_data\":\"list:${next_p}\"}"
		fi
		nav_row=",[${nav_btns}]"
	fi

	ctrl_row=", [{\"text\":\"🔄 Обновить\",\"callback_data\":\"list:${page}\"},{\"text\":\"⚡ Создать\",\"callback_data\":\"gen_menu\"},{\"text\":\"🏠 Меню\",\"callback_data\":\"menu\"}]"
	kb="{\"inline_keyboard\":[${btn_rows}${nav_row}${ctrl_row}]}"

	if [ "$pages" -gt 1 ]; then
		header_txt="<b>Активные коды (${total})</b> — стр. $((page + 1))/${pages}"
	else
		header_txt="<b>Активные коды (${total})</b>"
	fi

	msg="${header_txt}

${list_text}

<i>Нажмите на код, чтобы скопировать, или выберите кнопку ниже для редактирования:</i>"
	edit_msg "$chat" "$mid" "$msg" "$kb"
}

show_code_card() {
	chat="$1"
	code="$2"
	page="${3:-0}"
	mid="${4:-}"
	is_uint "$page" || page=0

	lock_acquire
	if ! get_code_info "$code"; then
		lock_release
		show_list "$chat" "$page" "$mid"
		return
	fi
	lock_release

	t_str=$(fmt_time "$G_SESS")
	s_str=$(fmt_speed "$G_DR" "$G_UR")

	msg="<b>Код:</b> <code>${code}</code>
<b>Время доступа:</b> ${t_str}
<b>Скорость:</b> ${s_str}

<i>Нажмите на код выше, чтобы скопировать.</i>"
	kb="{\"inline_keyboard\":[[{\"text\":\"⏱ Время\",\"callback_data\":\"tmenu:${code}:${page}\"},{\"text\":\"🚀 Скорость\",\"callback_data\":\"smenu:${code}:${page}\"}],[{\"text\":\"✏️ Переименовать\",\"callback_data\":\"ren:${code}:${page}\"},{\"text\":\"🗑 Удалить\",\"callback_data\":\"del:${code}:${page}\"}],[{\"text\":\"⬅️ К списку\",\"callback_data\":\"list:${page}\"}]]}"
	edit_msg "$chat" "$mid" "$msg" "$kb"
}

show_time_menu() {
	chat="$1"
	code="$2"
	page="${3:-0}"
	mid="${4:-}"

	msg="<b>Время доступа для</b> <code>${code}</code>

Выберите длительность сессии:"
	kb="{\"inline_keyboard\":[[{\"text\":\"30 мин\",\"callback_data\":\"settime:${code}:30:${page}\"},{\"text\":\"1 час\",\"callback_data\":\"settime:${code}:60:${page}\"},{\"text\":\"3 часа\",\"callback_data\":\"settime:${code}:180:${page}\"}],[{\"text\":\"12 часов\",\"callback_data\":\"settime:${code}:720:${page}\"},{\"text\":\"24 часа\",\"callback_data\":\"settime:${code}:1440:${page}\"},{\"text\":\"♾ Без лимита\",\"callback_data\":\"settime:${code}:0:${page}\"}],[{\"text\":\"⌨️ Ввести вручную\",\"callback_data\":\"ctim:${code}:${page}\"}],[{\"text\":\"⬅️ Назад\",\"callback_data\":\"code:${code}:${page}\"}]]}"
	edit_msg "$chat" "$mid" "$msg" "$kb"
}

show_speed_menu() {
	chat="$1"
	code="$2"
	page="${3:-0}"
	mid="${4:-}"

	msg="<b>Ограничение скорости для</b> <code>${code}</code>

Выберите лимит (↓ скачивание / ↑ отдача):"
	kb="{\"inline_keyboard\":[[{\"text\":\"Без лимита\",\"callback_data\":\"setspeed:${code}:0:0:${page}\"}],[{\"text\":\"↓5 / ↑2 Мбит\",\"callback_data\":\"setspeed:${code}:5000:2000:${page}\"},{\"text\":\"↓10 / ↑5 Мбит\",\"callback_data\":\"setspeed:${code}:10000:5000:${page}\"}],[{\"text\":\"↓25 / ↑10 Мбит\",\"callback_data\":\"setspeed:${code}:25000:10000:${page}\"},{\"text\":\"↓50 / ↑20 Мбит\",\"callback_data\":\"setspeed:${code}:50000:20000:${page}\"}],[{\"text\":\"⌨️ Ввести вручную\",\"callback_data\":\"cspd:${code}:${page}\"}],[{\"text\":\"⬅️ Назад\",\"callback_data\":\"code:${code}:${page}\"}]]}"
	edit_msg "$chat" "$mid" "$msg" "$kb"
}

show_gen_menu() {
	chat="$1"
	mid="${2:-}"

	msg="<b>Создание случайных кодов</b>

Сколько одноразовых кодов сгенерировать?"
	kb='{"inline_keyboard":[[{"text":"1 код","callback_data":"gencnt:1"},{"text":"3 кода","callback_data":"gencnt:3"}],[{"text":"5 кодов","callback_data":"gencnt:5"},{"text":"10 кодов","callback_data":"gencnt:10"}],[{"text":"🏠 Меню","callback_data":"menu"}]]}'
	edit_msg "$chat" "$mid" "$msg" "$kb"
}

show_gen_duration() {
	chat="$1"
	cnt="$2"
	mid="${3:-}"

	msg="<b>Создание кодов: ${cnt} шт.</b>

Выберите длительность доступа:"
	kb="{\"inline_keyboard\":[[{\"text\":\"30 мин\",\"callback_data\":\"genrun:${cnt}:30\"},{\"text\":\"1 час\",\"callback_data\":\"genrun:${cnt}:60\"},{\"text\":\"3 часа\",\"callback_data\":\"genrun:${cnt}:180\"}],[{\"text\":\"12 часов\",\"callback_data\":\"genrun:${cnt}:720\"},{\"text\":\"24 часа\",\"callback_data\":\"genrun:${cnt}:1440\"},{\"text\":\"♾ Без лимита\",\"callback_data\":\"genrun:${cnt}:0\"}],[{\"text\":\"⬅️ Назад\",\"callback_data\":\"gen_menu\"}]]}"
	edit_msg "$chat" "$mid" "$msg" "$kb"
}

show_add_duration() {
	chat="$1"
	code="$2"
	mid="${3:-}"

	msg="<b>Новый код:</b> <code>${code}</code>

Выберите длительность доступа:"
	kb="{\"inline_keyboard\":[[{\"text\":\"30 мин\",\"callback_data\":\"addrun:${code}:30\"},{\"text\":\"1 час\",\"callback_data\":\"addrun:${code}:60\"},{\"text\":\"3 часа\",\"callback_data\":\"addrun:${code}:180\"}],[{\"text\":\"12 часов\",\"callback_data\":\"addrun:${code}:720\"},{\"text\":\"24 часа\",\"callback_data\":\"addrun:${code}:1440\"},{\"text\":\"♾ Без лимита\",\"callback_data\":\"addrun:${code}:0\"}],[{\"text\":\"❌ Отмена\",\"callback_data\":\"cancel\"}]]}"
	edit_msg "$chat" "$mid" "$msg" "$kb"
}

show_clear_confirm() {
	chat="$1"
	mid="${2:-}"
	lock_acquire
	cnt=$(count_active)
	lock_release

	if [ "$cnt" -eq 0 ]; then
		show_list "$chat" 0 "$mid"
		return
	fi

	msg="<b>Удалить все активные коды (${cnt} шт.)?</b>

Это действие нельзя отменить."
	kb='{"inline_keyboard":[[{"text":"✅ Да, удалить все","callback_data":"clear_yes"},{"text":"❌ Отмена","callback_data":"menu"}]]}'
	edit_msg "$chat" "$mid" "$msg" "$kb"
}

# ===== DATA OPERATIONS =====

do_gen() {
	chat="$1"
	count="${2:-5}"
	mins="${3:-60}"
	dr="${4:-0}"
	ur="${5:-0}"
	mid="${6:-}"

	if ! is_uint "$count" || ! is_uint "$mins" || ! is_uint "$dr" || ! is_uint "$ur"; then
		send_msg "$chat" "Неверные числа. Пример: <code>/gen 5 60</code>"
		return
	fi
	if [ "$count" -lt 1 ] || [ "$count" -gt 50 ]; then
		send_msg "$chat" "Количество должно быть от 1 до 50."
		return
	fi

	lock_acquire
	gen_list=""
	i=0
	attempts=0
	while [ "$i" -lt "$count" ] && [ "$attempts" -lt 250 ]; do
		attempts=$((attempts + 1))
		raw=$(dd if=/dev/urandom bs=256 count=1 2>/dev/null | tr -dc '23456789abcdefghjkmnpqrstuvwxyz')
		[ "${#raw}" -lt 8 ] && continue
		p1=$(printf '%s' "$raw" | cut -c1-4)
		p2=$(printf '%s' "$raw" | cut -c5-8)
		code="${p1}-${p2}"
		code_exists "$code" && continue

		printf '%s,%s,%s,0,0,%s,0\n' "$code" "$dr" "$ur" "$mins" >> "$VOUCHER_ROLL"
		if [ -z "$gen_list" ]; then
			gen_list="• <code>${code}</code>"
		else
			gen_list="${gen_list}
• <code>${code}</code>"
		fi
		i=$((i + 1))
	done
	lock_release

	t_str=$(fmt_time "$mins")
	s_str=$(fmt_speed "$dr" "$ur")
	msg="<b>Создано кодов: ${i}</b> (${t_str} | ${s_str})

${gen_list}

<i>Нажмите на код, чтобы скопировать.</i>"
	kb='{"inline_keyboard":[[{"text":"📋 Все коды","callback_data":"list:0"},{"text":"⚡ Ещё","callback_data":"gen_menu"}],[{"text":"🏠 Меню","callback_data":"menu"}]]}'
	edit_msg "$chat" "$mid" "$msg" "$kb"
}

do_add() {
	code="$1"
	mins="${2:-60}"
	dr="${3:-0}"
	ur="${4:-0}"

	lock_acquire
	if code_exists "$code"; then
		lock_release
		return 1
	fi
	printf '%s,%s,%s,0,0,%s,0\n' "$code" "$dr" "$ur" "$mins" >> "$VOUCHER_ROLL"
	lock_release
	return 0
}

do_edit() {
	code="$1"
	new_mins="$2"
	new_dr="$3"
	new_ur="$4"

	lock_acquire
	found=0
	tmp_roll="${VOUCHER_ROLL}.tmp.$$"
	: > "$tmp_roll"

	if [ -f "$VOUCHER_ROLL" ]; then
		while IFS=',' read -r v_code v_dr v_ur v_dq v_uq v_sess v_used || [ -n "$v_code" ]; do
			c=$(norm_code "$v_code")
			[ -z "$c" ] && continue
			if [ "$c" = "$code" ]; then
				found=1
				f_sess="${new_mins:-${v_sess:-0}}"
				f_dr="${new_dr:-${v_dr:-0}}"
				f_ur="${new_ur:-${v_ur:-0}}"
				printf '%s,%s,%s,%s,%s,%s,0\n' \
					"$c" "$f_dr" "$f_ur" "${v_dq:-0}" "${v_uq:-0}" "$f_sess" >> "$tmp_roll"
			else
				v_used_c=$(printf '%s' "$v_used" | tr -d '\r')
				printf '%s,%s,%s,%s,%s,%s,%s\n' \
					"$v_code" "$v_dr" "$v_ur" "$v_dq" "$v_uq" "$v_sess" "${v_used_c:-0}" >> "$tmp_roll"
			fi
		done < "$VOUCHER_ROLL"
	fi

	if [ "$found" -eq 1 ]; then
		mv "$tmp_roll" "$VOUCHER_ROLL"
		lock_release
		return 0
	else
		rm -f "$tmp_roll"
		lock_release
		return 1
	fi
}

do_rename() {
	old_code="$1"
	new_code="$2"

	lock_acquire
	if [ "$old_code" != "$new_code" ] && code_exists "$new_code"; then
		lock_release
		return 2
	fi

	found=0
	tmp_roll="${VOUCHER_ROLL}.tmp.$$"
	: > "$tmp_roll"

	if [ -f "$VOUCHER_ROLL" ]; then
		while IFS=',' read -r v_code v_dr v_ur v_dq v_uq v_sess v_used || [ -n "$v_code" ]; do
			c=$(norm_code "$v_code")
			[ -z "$c" ] && continue
			v_used_c=$(printf '%s' "$v_used" | tr -d '\r')
			if [ "$c" = "$old_code" ]; then
				found=1
				printf '%s,%s,%s,%s,%s,%s,%s\n' \
					"$new_code" "${v_dr:-0}" "${v_ur:-0}" "${v_dq:-0}" "${v_uq:-0}" "${v_sess:-0}" "${v_used_c:-0}" >> "$tmp_roll"
			else
				printf '%s,%s,%s,%s,%s,%s,%s\n' \
					"$v_code" "$v_dr" "$v_ur" "$v_dq" "$v_uq" "$v_sess" "${v_used_c:-0}" >> "$tmp_roll"
			fi
		done < "$VOUCHER_ROLL"
	fi

	if [ "$found" -eq 1 ]; then
		mv "$tmp_roll" "$VOUCHER_ROLL"
		lock_release
		return 0
	else
		rm -f "$tmp_roll"
		lock_release
		return 1
	fi
}

do_del() {
	code="$1"
	lock_acquire
	found=0
	tmp_roll="${VOUCHER_ROLL}.tmp.$$"
	: > "$tmp_roll"

	if [ -f "$VOUCHER_ROLL" ]; then
		while IFS=',' read -r v_code v_dr v_ur v_dq v_uq v_sess v_used || [ -n "$v_code" ]; do
			c=$(norm_code "$v_code")
			[ -z "$c" ] && continue
			if [ "$c" = "$code" ]; then
				found=1
			else
				v_used_c=$(printf '%s' "$v_used" | tr -d '\r')
				printf '%s,%s,%s,%s,%s,%s,%s\n' \
					"$v_code" "$v_dr" "$v_ur" "$v_dq" "$v_uq" "$v_sess" "${v_used_c:-0}" >> "$tmp_roll"
			fi
		done < "$VOUCHER_ROLL"
	fi

	if [ "$found" -eq 1 ]; then
		mv "$tmp_roll" "$VOUCHER_ROLL"
		lock_release
		return 0
	else
		rm -f "$tmp_roll"
		lock_release
		return 1
	fi
}

# ===== HANDLERS =====

handle_callback() {
	cbid="$1"
	chat="$2"
	mid="$3"
	data="$4"

	[ "$chat" != "$ADMIN_CHAT_ID" ] && { answer_cb "$cbid"; return; }
	state_clear

	old_ifs="$IFS"
	IFS=':'
	set -f
	# shellcheck disable=SC2086
	set -- $data
	set +f
	IFS="$old_ifs"

	action="$1"
	a2="$2"
	a3="$3"
	a4="$4"
	a5="$5"

	case "$action" in
		noop)
			answer_cb "$cbid"
			;;
		menu)
			answer_cb "$cbid"
			show_main_menu "$chat" "$mid"
			;;
		cancel)
			answer_cb "$cbid" "Отменено"
			show_main_menu "$chat" "$mid"
			;;
		list)
			answer_cb "$cbid"
			show_list "$chat" "$a2" "$mid"
			;;
		gen_menu)
			answer_cb "$cbid"
			show_gen_menu "$chat" "$mid"
			;;
		gencnt)
			answer_cb "$cbid"
			show_gen_duration "$chat" "$a2" "$mid"
			;;
		genrun)
			answer_cb "$cbid" "Коды созданы"
			do_gen "$chat" "$a2" "$a3" 0 0 "$mid"
			;;
		add_start)
			answer_cb "$cbid"
			state_set "add_code"
			kb='{"inline_keyboard":[[{"text":"❌ Отмена","callback_data":"cancel"}]]}'
			edit_msg "$chat" "$mid" "<b>Добавление своего кода</b>

Отправьте желаемый код (4–24 символа: латиница, цифры, дефис).
<i>Пример:</i> <code>guest-2026</code>" "$kb"
			;;
		addrun)
			if do_add "$a2" "$a3" 0 0; then
				answer_cb "$cbid" "Код добавлен"
				show_code_card "$chat" "$a2" 0 "$mid"
			else
				answer_cb "$cbid" "Код уже существует"
				show_list "$chat" 0 "$mid"
			fi
			;;
		code)
			answer_cb "$cbid"
			show_code_card "$chat" "$a2" "$a3" "$mid"
			;;
		tmenu)
			answer_cb "$cbid"
			show_time_menu "$chat" "$a2" "$a3" "$mid"
			;;
		smenu)
			answer_cb "$cbid"
			show_speed_menu "$chat" "$a2" "$a3" "$mid"
			;;
		settime)
			if do_edit "$a2" "$a3" "" ""; then
				answer_cb "$cbid" "Время обновлено"
			else
				answer_cb "$cbid" "Код не найден"
			fi
			show_code_card "$chat" "$a2" "$a4" "$mid"
			;;
		setspeed)
			if do_edit "$a2" "" "$a3" "$a4"; then
				answer_cb "$cbid" "Скорость обновлена"
			else
				answer_cb "$cbid" "Код не найден"
			fi
			show_code_card "$chat" "$a2" "$a5" "$mid"
			;;
		ctim)
			answer_cb "$cbid"
			state_set "custom_time:${a2}:${a3}"
			kb="{\"inline_keyboard\":[[{\"text\":\"❌ Отмена\",\"callback_data\":\"code:${a2}:${a3}\"}]]}"
			edit_msg "$chat" "$mid" "<b>Время для</b> <code>${a2}</code>

Отправьте количество минут числом (<code>0</code> = без лимита).
<i>Пример:</i> <code>90</code>" "$kb"
			;;
		cspd)
			answer_cb "$cbid"
			state_set "custom_speed:${a2}:${a3}"
			kb="{\"inline_keyboard\":[[{\"text\":\"❌ Отмена\",\"callback_data\":\"code:${a2}:${a3}\"}]]}"
			edit_msg "$chat" "$mid" "<b>Скорость для</b> <code>${a2}</code>

Отправьте два числа в кбит/с: <b>скачивание отдача</b> (<code>0 0</code> = без лимита).
<i>Пример (15/5 Мбит/с):</i> <code>15000 5000</code>" "$kb"
			;;
		ren)
			answer_cb "$cbid"
			state_set "rename:${a2}:${a3}"
			kb="{\"inline_keyboard\":[[{\"text\":\"❌ Отмена\",\"callback_data\":\"code:${a2}:${a3}\"}]]}"
			edit_msg "$chat" "$mid" "<b>Переименование кода</b> <code>${a2}</code>

Отправьте новое имя кода (4–24 символа: латиница, цифры, дефис):" "$kb"
			;;
		del)
			if do_del "$a2"; then
				answer_cb "$cbid" "Код ${a2} удалён"
			else
				answer_cb "$cbid" "Код не найден"
			fi
			show_list "$chat" "$a3" "$mid"
			;;
		clear_ask)
			answer_cb "$cbid"
			show_clear_confirm "$chat" "$mid"
			;;
		clear_yes)
			lock_acquire
			: > "$VOUCHER_ROLL"
			lock_release
			answer_cb "$cbid" "Все коды удалены"
			show_main_menu "$chat" "$mid"
			;;
		*)
			answer_cb "$cbid"
			;;
	esac
}

handle_state_input() {
	chat="$1"
	text="$2"
	st="$3"

	old_ifs="$IFS"
	IFS=':'
	set -f
	# shellcheck disable=SC2086
	set -- $st
	set +f
	IFS="$old_ifs"

	s_act="$1"
	s_code="$2"
	s_page="${3:-0}"

	case "$s_act" in
		add_code)
			new_c=$(norm_code "$text")
			if ! is_valid_code "$new_c"; then
				kb='{"inline_keyboard":[[{"text":"❌ Отмена","callback_data":"cancel"}]]}'
				send_msg "$chat" "Неверный формат. Используйте 4–24 символа (латиница, цифры, дефис). Попробуйте снова:" "$kb"
				return
			fi
			lock_acquire
			if code_exists "$new_c"; then
				lock_release
				kb='{"inline_keyboard":[[{"text":"❌ Отмена","callback_data":"cancel"}]]}'
				send_msg "$chat" "Код <code>${new_c}</code> уже существует. Введите другой:" "$kb"
				return
			fi
			lock_release
			state_clear
			show_add_duration "$chat" "$new_c"
			;;
		rename)
			new_c=$(norm_code "$text")
			if ! is_valid_code "$new_c"; then
				kb="{\"inline_keyboard\":[[{\"text\":\"❌ Отмена\",\"callback_data\":\"code:${s_code}:${s_page}\"}]]}"
				send_msg "$chat" "Неверный формат. Используйте 4–24 символа (латиница, цифры, дефис). Попробуйте снова:" "$kb"
				return
			fi
			do_rename "$s_code" "$new_c"
			rc=$?
			if [ "$rc" -eq 0 ]; then
				state_clear
				show_code_card "$chat" "$new_c" "$s_page"
			elif [ "$rc" -eq 2 ]; then
				kb="{\"inline_keyboard\":[[{\"text\":\"❌ Отмена\",\"callback_data\":\"code:${s_code}:${s_page}\"}]]}"
				send_msg "$chat" "Код <code>${new_c}</code> уже существует. Введите другое имя:" "$kb"
			else
				state_clear
				send_msg "$chat" "Код <code>${s_code}</code> не найден."
				show_list "$chat" "$s_page"
			fi
			;;
		custom_time)
			mins=$(printf '%s' "$text" | tr -d ' \t\r\n')
			if ! is_uint "$mins"; then
				kb="{\"inline_keyboard\":[[{\"text\":\"❌ Отмена\",\"callback_data\":\"code:${s_code}:${s_page}\"}]]}"
				send_msg "$chat" "Введите целое число минут (<code>0</code> = без лимита):" "$kb"
				return
			fi
			state_clear
			do_edit "$s_code" "$mins" "" ""
			show_code_card "$chat" "$s_code" "$s_page"
			;;
		custom_speed)
			set -f
			# shellcheck disable=SC2086
			set -- $text
			set +f
			dr="$1"
			ur="${2:-$1}"
			if ! is_uint "$dr" || ! is_uint "$ur"; then
				kb="{\"inline_keyboard\":[[{\"text\":\"❌ Отмена\",\"callback_data\":\"code:${s_code}:${s_page}\"}]]}"
				send_msg "$chat" "Введите два числа в кбит/с через пробел (например <code>10000 5000</code> или <code>0 0</code>):" "$kb"
				return
			fi
			state_clear
			do_edit "$s_code" "" "$dr" "$ur"
			show_code_card "$chat" "$s_code" "$s_page"
			;;
	esac
}

handle_message() {
	chat="$1"
	text="$2"

	[ "$chat" != "$ADMIN_CHAT_ID" ] && return

	# Bottom reply keyboard buttons
	case "$text" in
		"📋 Коды")
			state_clear
			show_list "$chat" 0
			return
			;;
		"⚡ Создать коды")
			state_clear
			show_gen_menu "$chat"
			return
			;;
		"➕ Свой код")
			state_clear
			state_set "add_code"
			kb='{"inline_keyboard":[[{"text":"❌ Отмена","callback_data":"cancel"}]]}'
			send_msg "$chat" "<b>Добавление своего кода</b>

Отправьте желаемый код (4–24 символа: латиница, цифры, дефис).
<i>Пример:</i> <code>guest-2026</code>" "$kb"
			return
			;;
		"🏠 Меню")
			state_clear
			show_main_menu "$chat"
			return
			;;
	esac

	# Check if waiting for interactive input (unless user sent a slash command)
	case "$text" in
		/*)
			state_clear
			;;
		*)
			cur_state=$(state_get)
			if [ -n "$cur_state" ]; then
				handle_state_input "$chat" "$text" "$cur_state"
				return
			fi
			;;
	esac

	set -f
	# shellcheck disable=SC2086
	set -- $text
	set +f

	cmd="${1%%@*}"
	case "$cmd" in
		/start|/menu)
			send_msg "$chat" "Панель управления Wi-Fi кодами активирована." "$REPLY_KB"
			show_main_menu "$chat"
			;;
		/help)
			send_msg "$chat" "<b>Быстрые команды (помимо кнопок):</b>
/menu — главное меню
/list — список кодов
/gen [кол-во] [мин] [↓кбит] [↑кбит]
/add &lt;код&gt; [мин] [↓кбит] [↑кбит]
/edit &lt;код&gt; &lt;мин&gt; [↓кбит] [↑кбит]
/rename &lt;старый&gt; &lt;новый&gt;
/del &lt;код&gt;
/clear yes — удалить все" "$REPLY_KB"
			;;
		/list)
			show_list "$chat" 0
			;;
		/gen)
			do_gen "$chat" "$2" "$3" "$4" "$5"
			;;
		/add)
			c=$(norm_code "$2")
			if [ -z "$c" ] || ! is_valid_code "$c"; then
				send_msg "$chat" "Пример: <code>/add guest-2026 120</code>"
			elif ! is_uint "${3:-60}" || ! is_uint "${4:-0}" || ! is_uint "${5:-0}"; then
				send_msg "$chat" "Минуты и скорость должны быть числами."
			elif do_add "$c" "${3:-60}" "${4:-0}" "${5:-0}"; then
				show_code_card "$chat" "$c" 0
			else
				send_msg "$chat" "Код <code>${c}</code> уже существует."
			fi
			;;
		/edit)
			c=$(norm_code "$2")
			if [ -z "$c" ] || ! is_uint "$3"; then
				send_msg "$chat" "Пример: <code>/edit guest-2026 60 10000 5000</code>"
			elif do_edit "$c" "$3" "$4" "$5"; then
				show_code_card "$chat" "$c" 0
			else
				send_msg "$chat" "Код <code>${c}</code> не найден."
			fi
			;;
		/rename)
			old_c=$(norm_code "$2")
			new_c=$(norm_code "$3")
			if [ -z "$old_c" ] || ! is_valid_code "$new_c"; then
				send_msg "$chat" "Пример: <code>/rename old-code new-code</code>"
			else
				do_rename "$old_c" "$new_c"
				rc=$?
				if [ "$rc" -eq 0 ]; then
					show_code_card "$chat" "$new_c" 0
				elif [ "$rc" -eq 2 ]; then
					send_msg "$chat" "Код <code>${new_c}</code> уже существует."
				else
					send_msg "$chat" "Код <code>${old_c}</code> не найден."
				fi
			fi
			;;
		/del)
			c=$(norm_code "$2")
			if [ -z "$c" ]; then
				send_msg "$chat" "Пример: <code>/del guest-2026</code>"
			elif do_del "$c"; then
				send_msg "$chat" "Код <code>${c}</code> удалён."
			else
				send_msg "$chat" "Код <code>${c}</code> не найден."
			fi
			;;
		/clear)
			if [ "$2" = "yes" ]; then
				lock_acquire
				: > "$VOUCHER_ROLL"
				lock_release
				send_msg "$chat" "Все коды удалены."
			else
				show_clear_confirm "$chat"
			fi
			;;
		*)
			show_main_menu "$chat"
			;;
	esac
}

# Only run polling loop when executed directly (allows sourcing for tests)
if [ "${TG_BOT_TEST_MODE:-0}" = "0" ]; then
	offset=0
	[ -f "$OFFSET_FILE" ] && offset=$(cat "$OFFSET_FILE" 2>/dev/null)
	is_uint "$offset" || offset=0

	while true; do
		resp=$(curl -sS --connect-timeout 10 --max-time 40 \
			"${API_URL}/getUpdates?timeout=30&limit=1&offset=${offset}" 2>/dev/null)

		if [ -z "$resp" ]; then
			sleep 5
			continue
		fi

		ok=$(printf '%s' "$resp" | jsonfilter -e '@.ok' 2>/dev/null)
		if [ "$ok" != "true" ]; then
			sleep 10
			continue
		fi

		uid=$(printf '%s' "$resp" | jsonfilter -e '@.result[0].update_id' 2>/dev/null)
		if is_uint "$uid"; then
			offset=$((uid + 1))
			printf '%s\n' "$offset" > "$OFFSET_FILE"

			cb_id=$(printf '%s' "$resp" | jsonfilter -e '@.result[0].callback_query.id' 2>/dev/null)
			if [ -n "$cb_id" ]; then
				cb_chat=$(printf '%s' "$resp" | jsonfilter -e '@.result[0].callback_query.message.chat.id' 2>/dev/null)
				cb_mid=$(printf '%s' "$resp" | jsonfilter -e '@.result[0].callback_query.message.message_id' 2>/dev/null)
				cb_data=$(printf '%s' "$resp" | jsonfilter -e '@.result[0].callback_query.data' 2>/dev/null)
				handle_callback "$cb_id" "$cb_chat" "$cb_mid" "$cb_data"
			else
				chat_id=$(printf '%s' "$resp" | jsonfilter -e '@.result[0].message.chat.id' 2>/dev/null)
				msg_text=$(printf '%s' "$resp" | jsonfilter -e '@.result[0].message.text' 2>/dev/null)
				if [ -n "$chat_id" ] && [ -n "$msg_text" ]; then
					handle_message "$chat_id" "$msg_text"
				fi
			fi
		fi
	done
fi
