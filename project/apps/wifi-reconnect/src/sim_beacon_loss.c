/* 仅用于仿真。
 *
 * wifi_hwsim 不会把 AP 关闭告诉 STA（deauthenticate 是空实现，也没有 beacon
 * 丢失检测），这里在同一固件的 AP 关闭时替 STA 驱动上报断链事件。
 * 真实驱动自己会上报，硬件版本不要打开 CONFIG_APP_SIM_BEACON_LOSS。
 */
#include <zephyr/init.h>
#include <zephyr/net/net_if.h>
#include <zephyr/net/net_mgmt.h>
#include <zephyr/net/wifi_mgmt.h>

static struct net_mgmt_event_callback ap_cb;

static void ap_event_handler(struct net_mgmt_event_callback *cb, uint64_t mgmt_event,
			     struct net_if *iface)
{
	wifi_mgmt_raise_disconnect_result_event(net_if_get_wifi_sta(),
						WIFI_REASON_DISCONN_AP_LEAVING);
}

static int sim_beacon_loss_init(void)
{
	net_mgmt_init_event_callback(&ap_cb, ap_event_handler,
				     NET_EVENT_WIFI_AP_DISABLE_RESULT);
	net_mgmt_add_event_callback(&ap_cb);
	return 0;
}

SYS_INIT(sim_beacon_loss_init, APPLICATION, CONFIG_APPLICATION_INIT_PRIORITY);
