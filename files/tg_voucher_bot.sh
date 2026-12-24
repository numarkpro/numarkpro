
#!/bin/sh
# Lightweight Telegram Bot for openNDS one-time vouchers (OpenWrt / BusyBox ash)

CONF_FILE="/etc/opennds/tg_bot.conf"
[ -f "$CONF_FILE" ] && . "$CONF_FILE"

BOT_TOKEN="${BOT_TOKEN:-}"
ADMIN_CHAT_ID="${ADMIN_CHAT_ID:-}"
VOUCHER_ROLL="${VOUCHER_ROLL:-/tmp/ndslog/vouchers.txt}"
LOCK_DIR="/tmp/ndslog/.vouchers.lock"
OFFSET_FILE="/tmp/ndslog/.tg_offset"

if [ -z "$BOT_TOKEN" ] || [ -z "$ADMIN_CHAT_ID" ]; then
	logger -t tg_voucher_bot "BOT_TOKEN or ADMIN_CHAT_ID not set in $CONF_FILE"
	exit 1
fi

API_URL="https://api.telegram.org/bot${BOT_TOKEN}"
KEYBOARD='{"keyboard":[[{"text":"/list"},{"text":"/gen 1 60"}],[{"text":"/gen 5 60"},{"text":"/help"}]],"resize_keyboard":true}'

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
		printf 'no limit'
	else
		printf '↓%s ↑%s kbps' "$dr" "$ur"
	fi
}

fmt_time() {
	m="${1:-0}"
	if [ "$m" = "0" ]; then
		printf 'unlimited'
	else
		printf '%s min' "$m"
	fi
}

send_msg() {
	chat="$1"
	msg="$2"
	with_kb="${3:-0}"

	if [ "$with_kb" = "1" ]; then
		curl -sS --connect-timeout 10 --max-time 20 \
			-X POST "${API_URL}/sendMessage" \
			--data-urlencode "chat_id=${chat}" \
			--data-urlencode "text=${msg}" \
			-d "parse_mode=HTML" \
			--data-urlencode "reply_markup=${KEYBOARD}" >/dev/null 2>&1
	else
		curl -sS --connect-timeout 10 --max-time 20 \
			-X POST "${API_URL}/sendMessage" \
			--data-urlencode "chat_id=${chat}" \
			--data-urlencode "text=${msg}" \
			-d "parse_mode=HTML" >/dev/null 2>&1
	fi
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

cmd_help() {
	chat="$1"
	msg="<b>Wi-Fi Voucher Manager</b>

<b>Commands:</b>
/list — show all active codes as text
/gen [count] [min] [down] [up] — generate random codes
  <i>Example:</i> <code>/gen 5 60</code> or <code>/gen 3 120 10000 5000</code>
/add &lt;code&gt; [min] [down] [up] — add a custom code
  <i>Example:</i> <code>/add guest-2026 180</code>
/edit &lt;code&gt; &lt;min&gt; [down] [up] — change time/speed of a code
  <i>Example:</i> <code>/edit guest-2026 60 5000 2000</code>
/rename &lt;old&gt; &lt;new&gt; — rename an existing code
  <i>Example:</i> <code>/rename guest-2026 vip-2026</code>
/del &lt;code&gt; — delete a code
/clear — delete all codes

<i>Tip:</i> Tap any code to copy it. <code>0</code> = unlimited."
	send_msg "$chat" "$msg" 1
}

cmd_list() {
	chat="$1"
	lock_acquire
	total=0
	chunk=""
	chunk_n=0

	if [ -f "$VOUCHER_ROLL" ]; then
		while IFS=',' read -r v_code v_dr v_ur v_dq v_uq v_sess v_used || [ -n "$v_code" ]; do
			c=$(norm_code "$v_code")
			case "$c" in ""|\#*) continue ;; esac
			v_used_c=$(printf '%s' "$v_used" | tr -d ' \t\r')
			[ -n "$v_used_c" ] && [ "$v_used_c" != "0" ] && continue

			total=$((total + 1))
			chunk_n=$((chunk_n + 1))
			t_str=$(fmt_time "${v_sess:-0}")
			s_str=$(fmt_speed "${v_dr:-0}" "${v_ur:-0}")
			line="• <code>${c}</code> — ${t_str} | ${s_str}"

			if [ -z "$chunk" ]; then
				chunk="$line"
			else
				chunk="${chunk}
${line}"
			fi

			if [ "$chunk_n" -ge 50 ]; then
				send_msg "$chat" "<b>Active codes (part):</b>

${chunk}"
				chunk=""
				chunk_n=0
			fi
		done < "$VOUCHER_ROLL"
	fi
	lock_release

	if [ "$total" -eq 0 ]; then
		send_msg "$chat" "No active codes. Use <code>/gen 5 60</code> or <code>/add my-code 60</code>."
	elif [ -n "$chunk" ]; then
		send_msg "$chat" "<b>Active codes (${total}):</b>

${chunk}"
	fi
}

cmd_gen() {
	chat="$1"
	count="${2:-5}"
	mins="${3:-60}"
	dr="${4:-0}"
	ur="${5:-0}"

	if ! is_uint "$count" || ! is_uint "$mins" || ! is_uint "$dr" || ! is_uint "$ur"; then
		send_msg "$chat" "Invalid numbers. Example: <code>/gen 5 60</code> or <code>/gen 3 120 10000 5000</code>"
		return
	fi
	if [ "$count" -lt 1 ] || [ "$count" -gt 50 ]; then
		send_msg "$chat" "Count must be between 1 and 50."
		return
	fi

	lock_acquire
	gen_list=""
	i=0
	attempts=0
	while [ "$i" -lt "$count" ] && [ "$attempts" -lt 200 ]; do
		attempts=$((attempts + 1))
		raw=$(dd if=/dev/urandom bs=256 count=1 2>/dev/null | tr -dc '23456789abcdefghjkmnpqrstuvwxyz')
		[ "${#raw}" -lt 8 ] && continue
		p1=$(printf '%s' "$raw" | cut -c1-4)
		p2=$(printf '%s' "$raw" | cut -c5-8)
		code="${p1}-${p2}"

		if code_exists "$code"; then
			continue
		fi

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
	send_msg "$chat" "<b>Generated ${i} codes</b> (${t_str} | ${s_str}):

${gen_list}"
}

cmd_add() {
	chat="$1"
	code=$(norm_code "$2")
	mins="${3:-60}"
	dr="${4:-0}"
	ur="${5:-0}"

	if [ -z "$code" ] || ! is_valid_code "$code"; then
		send_msg "$chat" "Invalid code. Use 4-24 chars: letters, digits, hyphen.
Example: <code>/add guest-2026 120</code>"
		return
	fi
	if ! is_uint "$mins" || ! is_uint "$dr" || ! is_uint "$ur"; then
		send_msg "$chat" "Minutes and speeds must be numbers (0 = unlimited)."
		return
	fi

	lock_acquire
	if code_exists "$code"; then
		lock_release
		send_msg "$chat" "Code <code>${code}</code> already exists. Use <code>/edit ${code} ${mins}</code> to update it."
		return
	fi
	printf '%s,%s,%s,0,0,%s,0\n' "$code" "$dr" "$ur" "$mins" >> "$VOUCHER_ROLL"
	lock_release

	t_str=$(fmt_time "$mins")
	s_str=$(fmt_speed "$dr" "$ur")
	send_msg "$chat" "Added <code>${code}</code> — ${t_str} | ${s_str}"
}

cmd_edit() {
	chat="$1"
	code=$(norm_code "$2")
	new_mins="$3"
	new_dr="$4"
	new_ur="$5"

	if [ -z "$code" ] || [ -z "$new_mins" ]; then
		send_msg "$chat" "Usage: <code>/edit &lt;code&gt; &lt;min&gt; [down_kbps] [up_kbps]</code>
Example: <code>/edit 1234-abcd 180</code>"
		return
	fi
	if ! is_uint "$new_mins"; then
		send_msg "$chat" "Minutes must be a number (0 = unlimited). To rename a code, use <code>/rename &lt;old&gt; &lt;new&gt;</code>."
		return
	fi
	if [ -n "$new_dr" ] && ! is_uint "$new_dr"; then
		send_msg "$chat" "Download speed must be a number in kbps (0 = no limit)."
		return
	fi
	if [ -n "$new_ur" ] && ! is_uint "$new_ur"; then
		send_msg "$chat" "Upload speed must be a number in kbps (0 = no limit)."
		return
	fi

	lock_acquire
	found=0
	final_dr="0"
	final_ur="0"
	tmp_roll="${VOUCHER_ROLL}.tmp.$$"
	: > "$tmp_roll"

	if [ -f "$VOUCHER_ROLL" ]; then
		while IFS=',' read -r v_code v_dr v_ur v_dq v_uq v_sess v_used || [ -n "$v_code" ]; do
			c=$(norm_code "$v_code")
			[ -z "$c" ] && continue
			if [ "$c" = "$code" ]; then
				found=1
				final_dr="${new_dr:-${v_dr:-0}}"
				final_ur="${new_ur:-${v_ur:-0}}"
				printf '%s,%s,%s,%s,%s,%s,0\n' \
					"$c" "$final_dr" "$final_ur" "${v_dq:-0}" "${v_uq:-0}" "$new_mins" >> "$tmp_roll"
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
		t_str=$(fmt_time "$new_mins")
		s_str=$(fmt_speed "$final_dr" "$final_ur")
		send_msg "$chat" "Updated <code>${code}</code> — ${t_str} | ${s_str}"
	else
		rm -f "$tmp_roll"
		lock_release
		send_msg "$chat" "Code <code>${code}</code> not found."
	fi
}

cmd_rename() {
	chat="$1"
	old_code=$(norm_code "$2")
	new_code=$(norm_code "$3")

	if [ -z "$old_code" ] || [ -z "$new_code" ]; then
		send_msg "$chat" "Usage: <code>/rename &lt;old_code&gt; &lt;new_code&gt;</code>"
		return
	fi
	if ! is_valid_code "$new_code"; then
		send_msg "$chat" "Invalid new code. Use 4-24 chars: letters, digits, hyphen."
		return
	fi

	lock_acquire
	if [ "$old_code" != "$new_code" ] && code_exists "$new_code"; then
		lock_release
		send_msg "$chat" "Code <code>${new_code}</code> already exists."
		return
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
		send_msg "$chat" "Renamed <code>${old_code}</code> → <code>${new_code}</code>"
	else
		rm -f "$tmp_roll"
		lock_release
		send_msg "$chat" "Code <code>${old_code}</code> not found."
	fi
}

cmd_del() {
	chat="$1"
	code=$(norm_code "$2")

	if [ -z "$code" ]; then
		send_msg "$chat" "Usage: <code>/del &lt;code&gt;</code>"
		return
	fi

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
		send_msg "$chat" "Deleted <code>${code}</code>"
	else
		rm -f "$tmp_roll"
		lock_release
		send_msg "$chat" "Code <code>${code}</code> not found."
	fi
}

cmd_clear() {
	chat="$1"
	confirm="$2"

	if [ "$confirm" != "yes" ]; then
		send_msg "$chat" "To delete ALL codes, send: <code>/clear yes</code>"
		return
	fi

	lock_acquire
	: > "$VOUCHER_ROLL"
	lock_release
	send_msg "$chat" "All codes have been deleted."
}

handle_message() {
	chat="$1"
	text="$2"

	[ "$chat" != "$ADMIN_CHAT_ID" ] && return

	set -f
	# shellcheck disable=SC2086
	set -- $text
	set +f

	cmd="${1%%@*}"
	case "$cmd" in
		/start|/help) cmd_help "$chat" ;;
		/list)        cmd_list "$chat" ;;
		/gen)         cmd_gen "$chat" "$2" "$3" "$4" "$5" ;;
		/add)         cmd_add "$chat" "$2" "$3" "$4" "$5" ;;
		/edit)        cmd_edit "$chat" "$2" "$3" "$4" "$5" ;;
		/rename)      cmd_rename "$chat" "$2" "$3" ;;
		/del)         cmd_del "$chat" "$2" ;;
		/clear)       cmd_clear "$chat" "$2" ;;
		*)            send_msg "$chat" "Unknown command. Send /help to see all commands." ;;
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

			chat_id=$(printf '%s' "$resp" | jsonfilter -e '@.result[0].message.chat.id' 2>/dev/null)
			msg_text=$(printf '%s' "$resp" | jsonfilter -e '@.result[0].message.text' 2>/dev/null)

			if [ -n "$chat_id" ] && [ -n "$msg_text" ]; then
				handle_message "$chat_id" "$msg_text"
			fi
		fi
	done
fi
