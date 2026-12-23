/* 起步应用：Wi-Fi STA 断线自动重连。
 *
 * STA 自动重连：连接意外断开后按 1s、2s、4s ... 60s 退避重试，连上后复位。
 * 凭据用 `reconnect set <ssid> <psk> [channel]` 设置（仅存 RAM），没设置就不重连。
 *
 * supplicant 断链后会自己重试，所以每次断链或尝试失败都先发 disconnect 让它停下，
 * 重试节奏完全由这里控制。
 */
#include <errno.h>
#include <stdlib.h>
#include <string.h>

#include <zephyr/kernel.h>
#include <zephyr/net/net_if.h>
#include <zephyr/net/net_mgmt.h>
#include <zephyr/net/wifi_mgmt.h>
#include <zephyr/shell/shell.h>
#include <zephyr/sys/printk.h>
#include <zephyr/sys/util.h>

#define BACKOFF_MIN_S     1
#define BACKOFF_MAX_S     60
/* 一次尝试迟迟没有结果事件时按失败处理 */
#define ATTEMPT_TIMEOUT_S 15

enum state {
	IDLE,       /* 不重连 */
	CONNECTED,  /* 已连接，盯着断链 */
	WAITING,    /* 退避中 */
	ATTEMPTING, /* 已发起连接，等结果 */
};

struct wifi_evt {
	uint64_t event;
	int status;
};

static struct {
	char ssid[WIFI_SSID_MAX_LEN + 1];
	char psk[WIFI_PSK_MAX_LEN + 1];
	uint8_t channel;
} creds;
static K_MUTEX_DEFINE(creds_lock);

/* 以下状态只在 reconnect_q 线程里读写 */
static enum state state = IDLE;
static uint32_t backoff_s = BACKOFF_MIN_S;
/* 自己发的 disconnect 还有几个 DISCONNECT_COMPLETE 没收到；多出来的就是用户发的 */
static unsigned int own_disconnects;

K_MSGQ_DEFINE(evt_q, sizeof(struct wifi_evt), 16, 8);
static K_THREAD_STACK_DEFINE(reconnect_stack, 5200);
static struct k_work_q reconnect_q;
static struct k_work evt_work;
static struct k_work_delayable timer_work;
static struct net_mgmt_event_callback wifi_cb;

static void stop_supplicant(void)
{
	own_disconnects++;
	if (net_mgmt(NET_REQUEST_WIFI_DISCONNECT, net_if_get_wifi_sta(), NULL, 0) != 0) {
		own_disconnects--;
	}
}

static void schedule_retry(void)
{
	state = WAITING;
	printk("reconnect: retry in %u s\n", backoff_s);
	k_work_reschedule_for_queue(&reconnect_q, &timer_work, K_SECONDS(backoff_s));
	backoff_s = MIN(backoff_s * 2, BACKOFF_MAX_S);
}

static void attempt_failed(void)
{
	stop_supplicant();
	schedule_retry();
}

static void attempt_connect(void)
{
	struct wifi_connect_req_params params = {0};
	int ret;

	state = ATTEMPTING;
	k_work_reschedule_for_queue(&reconnect_q, &timer_work, K_SECONDS(ATTEMPT_TIMEOUT_S));
	printk("reconnect: connecting\n");

	k_mutex_lock(&creds_lock, K_FOREVER);
	params.ssid = (const uint8_t *)creds.ssid;
	params.ssid_length = strlen(creds.ssid);
	params.psk = (const uint8_t *)creds.psk;
	params.psk_length = strlen(creds.psk);
	params.channel = creds.channel;
	params.band = WIFI_FREQ_BAND_UNKNOWN;
	params.security = WIFI_SECURITY_TYPE_PSK;
	params.mfp = WIFI_MFP_OPTIONAL;
	params.timeout = SYS_FOREVER_MS;
	ret = net_mgmt(NET_REQUEST_WIFI_CONNECT, net_if_get_wifi_sta(), &params, sizeof(params));
	k_mutex_unlock(&creds_lock);

	if (ret != 0) {
		printk("reconnect: connect request failed (%d)\n", ret);
		attempt_failed();
	}
}

static void handle_event(const struct wifi_evt *evt)
{
	switch (evt->event) {
	case NET_EVENT_WIFI_CONNECT_RESULT:
		if (evt->status == 0) {
			state = CONNECTED;
			backoff_s = BACKOFF_MIN_S;
			k_work_cancel_delayable(&timer_work);
		} else if (state == ATTEMPTING) {
			attempt_failed();
		}
		break;
	case NET_EVENT_WIFI_DISCONNECT_RESULT:
		/* 用户主动断开也会先走到这里，随后的 DISCONNECT_COMPLETE 会撤销重试 */
		if (state == CONNECTED) {
			bool have_creds;

			k_mutex_lock(&creds_lock, K_FOREVER);
			have_creds = creds.ssid[0] != '\0';
			k_mutex_unlock(&creds_lock);

			if (have_creds) {
				stop_supplicant();
				schedule_retry();
			} else {
				state = IDLE;
			}
		}
		break;
	case NET_EVENT_WIFI_DISCONNECT_COMPLETE:
		if (own_disconnects > 0) {
			own_disconnects--;
			break;
		}
		k_work_cancel_delayable(&timer_work);
		/* 正在进行的尝试可能晚于用户的 disconnect 生效，一并撤掉 */
		if (state == ATTEMPTING) {
			stop_supplicant();
		}
		state = IDLE;
		backoff_s = BACKOFF_MIN_S;
		break;
	}
}

static void evt_work_handler(struct k_work *work)
{
	struct wifi_evt evt;

	while (k_msgq_get(&evt_q, &evt, K_NO_WAIT) == 0) {
		handle_event(&evt);
	}
}

static void timer_work_handler(struct k_work *work)
{
	/* 先处理排队中的事件，避免用户刚断开又被这里连上 */
	evt_work_handler(NULL);

	/* 上面处理事件时定时器可能已重新安排，这次到期就作废 */
	if (k_work_delayable_remaining_get(&timer_work) != 0) {
		return;
	}

	if (state == WAITING) {
		attempt_connect();
	} else if (state == ATTEMPTING) {
		attempt_failed();
	}
}

static void wifi_event_handler(struct net_mgmt_event_callback *cb, uint64_t mgmt_event,
			       struct net_if *iface)
{
	const struct wifi_status *status = cb->info;
	struct wifi_evt evt = {.event = mgmt_event, .status = status->status};

	if (iface != net_if_get_wifi_sta()) {
		return;
	}

	if (k_msgq_put(&evt_q, &evt, K_NO_WAIT) != 0) {
		printk("reconnect: event queue full\n");
	}
	k_work_submit_to_queue(&reconnect_q, &evt_work);
}

static int cmd_reconnect_set(const struct shell *sh, size_t argc, char **argv)
{
	size_t ssid_len = strlen(argv[1]);
	size_t psk_len = strlen(argv[2]);
	unsigned long channel = WIFI_CHANNEL_ANY;

	if (ssid_len == 0 || ssid_len > WIFI_SSID_MAX_LEN || psk_len < WIFI_PSK_MIN_LEN ||
	    psk_len > WIFI_PSK_MAX_LEN) {
		shell_error(sh, "invalid ssid or psk length");
		return -EINVAL;
	}

	if (argc > 3) {
		char *end;

		channel = strtoul(argv[3], &end, 10);
		if (*end != '\0' || channel == 0 || channel > WIFI_CHANNEL_MAX) {
			shell_error(sh, "invalid channel");
			return -EINVAL;
		}
	}

	k_mutex_lock(&creds_lock, K_FOREVER);
	strcpy(creds.ssid, argv[1]);
	strcpy(creds.psk, argv[2]);
	creds.channel = channel;
	k_mutex_unlock(&creds_lock);

	shell_print(sh, "credentials saved");
	return 0;
}

SHELL_STATIC_SUBCMD_SET_CREATE(reconnect_cmds,
	SHELL_CMD_ARG(set, NULL, "<ssid> <psk> [channel]", cmd_reconnect_set, 3, 1),
	SHELL_SUBCMD_SET_END
);
SHELL_CMD_REGISTER(reconnect, &reconnect_cmds, "STA auto reconnect", NULL);

int main(void)
{
	k_work_init(&evt_work, evt_work_handler);
	k_work_init_delayable(&timer_work, timer_work_handler);
	k_work_queue_start(&reconnect_q, reconnect_stack,
			   K_THREAD_STACK_SIZEOF(reconnect_stack),
			   K_PRIO_PREEMPT(8), NULL);

	net_mgmt_init_event_callback(&wifi_cb, wifi_event_handler,
				     NET_EVENT_WIFI_CONNECT_RESULT |
				     NET_EVENT_WIFI_DISCONNECT_RESULT |
				     NET_EVENT_WIFI_DISCONNECT_COMPLETE);
	net_mgmt_add_event_callback(&wifi_cb);
	return 0;
}
