#property copyright "Ruihao-cn"
#property link      "https://github.com/Ruihao-cn/trade"
#property version   "1.00-KC"
#property strict

#ifndef OBJPROP_COLOR_BACKGROUND
#define OBJPROP_BGCOLOR OBJPROP_COLOR
#else
#define OBJPROP_BGCOLOR ((ENUM_OBJECT_PROPERTY_INTEGER)OBJPROP_COLOR_BACKGROUND)
#endif

#include <Trade/Trade.mqh>
CTrade trade;

#include "StrategyControl.mqh"

#define DING_INSTANCE_DEFAULT "Mtg_Cent_KC_EA"
#include "DingNotify.mqh"


// =========================
// Module: Enums
// =========================
enum SideId
{
   SIDE_BUY = 0,
   SIDE_SELL = 1,
   SIDE_COUNT = 2
};

enum SideState
{
   SIDE_STATE_IDLE = 0,
   SIDE_STATE_OPENING = 1,
   SIDE_STATE_ADDING = 2,
   SIDE_STATE_CLOSING = 3,
   SIDE_STATE_COOLING = 4
};

enum SideAction
{
   SIDE_ACTION_NONE = 0,
   SIDE_ACTION_OPEN = 1,
   SIDE_ACTION_ADD = 2,
   SIDE_ACTION_CLOSE = 3
};


// =========================
// Module: Structs
// =========================
struct SideConfig
{
   int magic;
   ENUM_ORDER_TYPE type;
   string label;
};

struct SideSnapshot
{
   int count;
   double profit;
   double last_open_price;
   long last_time;
};

struct SideRuntime
{
   SideState state;
   bool enabled;
   SideAction pending;
   SideAction inflight;
   ulong inflight_ms;
   ulong last_send_ms;
   ulong backoff_until_ms;
   datetime cooldown_until;
   bool sl_triggered;
   int expected_count;
   double last_entry_price;
   long last_entry_time_msc;
};

// ==========================================
// Module: Inputs
// ==========================================
input group "=== Magic & Lot Settings ==="
input int    InpMagicBuy      = 888001;
input int    InpMagicSell     = 888002;
input double InpLotBase       = 0.1;
input double InpDist          = 2.5;
input double InpAtrDistMin  = 2.5;
input double InpAtrDistMax  = 6.0;
input double InpMult          = 2.0;
input int    InpMaxLayers     = 8;
input double InpTP_Money_All  = 50.0;
input double InpTP_Money_L1   = 25.0;
input double InpTP_Money_L2   = 30.0;
input double InpStratMaxLoss  = 20000.0;
input int    InpCooldownSec   = 1;
input int    InpSlippagePoints = 50;
input int    InpMaxSpreadPoints = 400;
input bool   InpRiskWindowEnable = true;
input int    InpRiskStartMinUTC  = 1290;
input int    InpRiskEndMinUTC    = 1410;

input group "=== Core & Timing Settings ==="
input int    InpUiPollMs          = 500;
input int    InpLogicIntervalMs   = 100;
input int    InpMinSendIntervalMs = 150;
input int    InpCloseRetryMs      = 800;
input int    InpFailBackoffMs     = 300;
input int    InpInflightTimeoutMs = 5000;
input int    InpRealizedUpdateMinMs = 500;

input group "=== Control & Publish Settings ==="
input int    InpCmdPollMs       = 200;
input int    InpPublishMs       = 500;

input int    InpRealAtrPeriod        = 14;

input group "=== Chart Panel Settings ==="
input bool   InpChartPanel       = true;
input int    InpPanelX            = 10;
input int    InpPanelY            = 20;
input int    InpPanelFontSize     = 10;
input int    InpPanelUpdateMs     = 2000;

input group "=== Power Saving Mode ==="
input bool   InpLowPowerMode        = true;
input int    InpLowPowerUiPollMs    = 500;
input int    InpLowPowerLogicMs     = 200;
input int    InpLowPowerPanelMs     = 2000;
input int    InpLowPowerCmdMs       = 1000;
input int    InpLowPowerPublishMs   = 2000;
input bool   InpLowPowerBlockChartEvent = true;

// ==========================================
// Module: Globals
// ==========================================
SideConfig g_cfg[SIDE_COUNT];
SideSnapshot g_snap[SIDE_COUNT];
SideRuntime g_side[SIDE_COUNT];

int    day_of_year = -1;
double daily_realized_buy = 0.0;
double daily_realized_sell = 0.0;
double daily_realized_total = 0.0;
double daily_trade_volume = 0.0;
int daily_stoploss_count = 0;

int g_report_day_cn = -1;
bool g_report_morning_sent = false;
bool g_report_evening_sent = false;
#define MAX_SL_EVENTS 8
struct StoplossEvent
{
   datetime time;
   SideId side;
   double loss;
};

StoplossEvent g_sl_events[MAX_SL_EVENTS];
int g_sl_event_count = 0;
string g_stoploss_text = "None";
string last_action_msg = "Initializing...";

bool g_strategy_enabled = true;
bool g_need_realized_update = true;
int g_kc_handle = INVALID_HANDLE; // <-- MODIFIED: Keltner Channel handle
int g_atr_handle = INVALID_HANDLE;
bool g_global_sl_triggered = false;
ulong g_last_panel_ms = 0;
string g_panel_prefix = "MTG_PANEL_";
bool g_panel_ready = false;
string g_btn_flash_name = "";
ulong g_btn_flash_until = 0;

int g_ui_poll_ms = 0;
int g_logic_interval_ms = 0;
int g_panel_update_ms = 0;
int g_cmd_poll_ms = 0;
int g_publish_ms = 0;
bool g_block_chart_event = false;

color C_BG        = C'230,230,230';
color C_BORDER    = C'120,120,120';
color C_TEXT_MAIN = C'20,20,20';
color C_TEXT_SUB  = C'60,60,60';
color C_ACCENT    = C'140,100,0';
color C_UP        = C'0,70,130';
color C_DN        = C'140,60,0';
color C_WARN      = C'160,90,0';
color C_BTN_BG    = C'200,200,200';
color C_PANIC_BG  = C'160,80,0';

bool g_layer5_notified[SIDE_COUNT];
ulong g_last_core_ms = 0;
ulong g_last_cmd_seq = 0;
ulong g_last_cmd_poll_ms = 0;
ulong g_last_publish_ms = 0;
ulong g_last_realized_update_ms = 0;
int g_timer_ms = 100;

// ==========================================
// Module: Helper Functions
// ==========================================
int ClampMs(int value, int min_value, int max_value)
{
   return (int)MathMax(min_value, MathMin(value, max_value));
}

void InitSides()
{
   g_cfg[SIDE_BUY].magic = InpMagicBuy;
   g_cfg[SIDE_BUY].type = ORDER_TYPE_BUY;
   g_cfg[SIDE_BUY].label = "BUY";

   g_cfg[SIDE_SELL].magic = InpMagicSell;
   g_cfg[SIDE_SELL].type = ORDER_TYPE_SELL;
   g_cfg[SIDE_SELL].label = "SELL";

   for(int i = 0; i < SIDE_COUNT; i++) {
      g_side[i].state = SIDE_STATE_IDLE;
      g_side[i].enabled = true;
      g_side[i].pending = SIDE_ACTION_NONE;
      g_side[i].inflight = SIDE_ACTION_NONE;
      g_side[i].inflight_ms = 0;
      g_side[i].last_send_ms = 0;
      g_side[i].backoff_until_ms = 0;
      g_side[i].cooldown_until = 0;
      g_side[i].sl_triggered = false;
      g_side[i].expected_count = 0;
      g_side[i].last_entry_price = 0.0;
      g_side[i].last_entry_time_msc = 0;
      g_layer5_notified[i] = false;
   }
}

int GetStepDigits(double step)
{
   int digits = 0;
   double tmp = step;
   while(digits < 8 && MathAbs(tmp - MathRound(tmp)) > 0.0000001) {
      tmp *= 10.0;
      digits++;
   }
   return digits;
}

double NormalizeVolume(double volume)
{
   double min_vol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double max_vol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0) step = 0.01;

   double clamped = MathMax(min_vol, MathMin(volume, max_vol));
   double steps = MathFloor(clamped / step + 0.0000001);
   double norm = steps * step;
   if(norm < min_vol) norm = min_vol;

   int digits = GetStepDigits(step);
   return NormalizeDouble(norm, digits);
}

double NowSeconds()
{
   return (double)TimeCurrent() + (double)(GetTickCount() % 1000) / 1000.0;
}

bool AcquireTradeLock(const string &name, int hold_ms)
{
   if(hold_ms <= 0) return true;
   double now = NowSeconds();
   double cur = GVGet(name, 0.0);
   if(cur > now) return false;
   double expires = now + ((double)hold_ms / 1000.0);
   return GlobalVariableSetOnCondition(name, expires, cur);
}

bool TryAcquireOrderGuard(SideId side, SideAction action)
{
   if(action != SIDE_ACTION_OPEN && action != SIDE_ACTION_ADD) return true;
   int guard_ms = InpMinSendIntervalMs + 200;
   if(guard_ms < 800) guard_ms = 800;
   string tag = (action == SIDE_ACTION_OPEN) ? "OPEN" : "ADD";
   string name = StringFormat("GV_MTG_LOCK_%s_%s_%d", tag, _Symbol, g_cfg[side].magic);
   return AcquireTradeLock(name, guard_ms);
}

void ResetSnapshot(SideSnapshot &snap)
{
   snap.count = 0;
   snap.profit = 0.0;
   snap.last_open_price = 0.0;
   snap.last_time = 0;
}

void UpdateSnapshots()
{
   for(int i = 0; i < SIDE_COUNT; i++) ResetSnapshot(g_snap[i]);

   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      long magic = PositionGetInteger(POSITION_MAGIC);

      SideId side = SIDE_COUNT;
      if(magic == g_cfg[SIDE_BUY].magic) side = SIDE_BUY;
      else if(magic == g_cfg[SIDE_SELL].magic) side = SIDE_SELL;
      else continue;

      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;

      g_snap[side].count++;
      g_snap[side].profit += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);

      long pos_time = PositionGetInteger(POSITION_TIME_MSC);
      if(pos_time > g_snap[side].last_time) {
         g_snap[side].last_time = pos_time;
         g_snap[side].last_open_price = PositionGetDouble(POSITION_PRICE_OPEN);
      }
   }

   for(int i = 0; i < SIDE_COUNT; i++) {
      if(g_snap[i].count > 0) {
         g_side[i].last_entry_price = g_snap[i].last_open_price;
      } else {
         g_side[i].last_entry_price = 0.0;
      }
   }
}

int MaxInt(int a, int b)
{
   return (a > b ? a : b);
}

void ApplyPowerSave()
{
   g_ui_poll_ms = InpUiPollMs;
   g_logic_interval_ms = InpLogicIntervalMs;
   g_panel_update_ms = InpPanelUpdateMs;
   g_cmd_poll_ms = InpCmdPollMs;
   g_publish_ms = InpPublishMs;
   g_block_chart_event = false;

   if(InpLowPowerMode) {
      g_ui_poll_ms = MaxInt(g_ui_poll_ms, InpLowPowerUiPollMs);
      g_logic_interval_ms = MaxInt(g_logic_interval_ms, InpLowPowerLogicMs);
      g_panel_update_ms = MaxInt(g_panel_update_ms, InpLowPowerPanelMs);
      g_cmd_poll_ms = MaxInt(g_cmd_poll_ms, InpLowPowerCmdMs);
      g_publish_ms = MaxInt(g_publish_ms, InpLowPowerPublishMs);
      g_block_chart_event = InpLowPowerBlockChartEvent;
   }
}

void InitControlGlobals()
{
   GVGet(GV_MTG_ENABLED, 0);
   GVGet(GV_MTG_BUY_ENABLED, 1);
   GVGet(GV_MTG_SELL_ENABLED, 1);
   GVGet(GV_MTG_ACTION_SEQ, 0);
   GVGet(GV_MTG_ACTION, 0);
   GVGet(GV_MTG_SL_SEQ, 0);
   GVGet(GV_MTG_SL_TIME, 0);
   GVGet(GV_MTG_SL_SIDE, 0);
   GVGet(GV_MTG_SL_LOSS, 0);
}

void SyncControlFlags()
{
   g_strategy_enabled = (GVGet(GV_MTG_ENABLED, 0) > 0.5);
   g_side[SIDE_BUY].enabled = (GVGet(GV_MTG_BUY_ENABLED, 1) > 0.5);
   g_side[SIDE_SELL].enabled = (GVGet(GV_MTG_SELL_ENABLED, 1) > 0.5);
}

void ApplyControlAction(ControlActionMtg action)
{
   switch(action) {
      case MTG_ACTION_OPEN_BUY:
         g_side[SIDE_BUY].enabled = true;
         GVSet(GV_MTG_BUY_ENABLED, 1);
         g_side[SIDE_BUY].cooldown_until = 0;
         QueueSideAction(SIDE_BUY, SIDE_ACTION_OPEN);
         break;
      case MTG_ACTION_OPEN_SELL:
         g_side[SIDE_SELL].enabled = true;
         GVSet(GV_MTG_SELL_ENABLED, 1);
         g_side[SIDE_SELL].cooldown_until = 0;
         QueueSideAction(SIDE_SELL, SIDE_ACTION_OPEN);
         break;
      case MTG_ACTION_CLOSE_BUY:
         g_side[SIDE_BUY].enabled = false;
         GVSet(GV_MTG_BUY_ENABLED, 0);
         QueueSideAction(SIDE_BUY, SIDE_ACTION_CLOSE);
         break;
      case MTG_ACTION_CLOSE_SELL:
         g_side[SIDE_SELL].enabled = false;
         GVSet(GV_MTG_SELL_ENABLED, 0);
         QueueSideAction(SIDE_SELL, SIDE_ACTION_CLOSE);
         break;
      case MTG_ACTION_TOGGLE:
         g_strategy_enabled = !g_strategy_enabled;
         GVSet(GV_MTG_ENABLED, g_strategy_enabled ? 1 : 0);
         last_action_msg = g_strategy_enabled ? "EA Enabled" : "EA Disabled";
         break;
      case MTG_ACTION_PANIC:
         g_strategy_enabled = false;
         GVSet(GV_MTG_ENABLED, 0);
         g_side[SIDE_BUY].enabled = false;
         g_side[SIDE_SELL].enabled = false;
         GVSet(GV_MTG_BUY_ENABLED, 0);
         GVSet(GV_MTG_SELL_ENABLED, 0);
         QueueSideAction(SIDE_BUY, SIDE_ACTION_CLOSE);
         QueueSideAction(SIDE_SELL, SIDE_ACTION_CLOSE);
         last_action_msg = "PANIC CLOSE";
         DingNotify("PANIC", "-", 0.0, 0.0);
         break;
      default:
         break;
   }
}

void TriggerGlobalStop(const string reason)
{
   if(g_global_sl_triggered) return;
   g_global_sl_triggered = true;
   g_strategy_enabled = false;
   GVSet(GV_MTG_ENABLED, 0);
   g_side[SIDE_BUY].enabled = false;
   g_side[SIDE_SELL].enabled = false;
   GVSet(GV_MTG_BUY_ENABLED, 0);
   GVSet(GV_MTG_SELL_ENABLED, 0);
   QueueSideAction(SIDE_BUY, SIDE_ACTION_CLOSE);
   QueueSideAction(SIDE_SELL, SIDE_ACTION_CLOSE);
   last_action_msg = reason;
}

void PollControlCommands(ulong now_ms)
{
   if(now_ms - g_last_cmd_poll_ms < (ulong)g_cmd_poll_ms) return;
   g_last_cmd_poll_ms = now_ms;

   double seq = GVGet(GV_MTG_ACTION_SEQ, 0);
   if((ulong)seq == g_last_cmd_seq) return;
   g_last_cmd_seq = (ulong)seq;

   int action = (int)GVGet(GV_MTG_ACTION, 0);
   ApplyControlAction((ControlActionMtg)action);
}

void PublishMetrics(ulong now_ms)
{
   if(now_ms - g_last_publish_ms < (ulong)g_publish_ms) return;
   g_last_publish_ms = now_ms;

   double flt_buy = g_snap[SIDE_BUY].profit;
   double flt_sell = g_snap[SIDE_SELL].profit;
   double total_day = daily_realized_total + flt_buy + flt_sell;
   double daily_buy_total = daily_realized_buy;
   double daily_sell_total = daily_realized_sell;

   GVSet(GV_MTG_DAY_TOTAL, total_day);
   GVSet(GV_MTG_BUY_DAY_TOTAL, daily_buy_total);
   GVSet(GV_MTG_SELL_DAY_TOTAL, daily_sell_total);
   GVSet(GV_MTG_BUY_FLOAT, flt_buy);
   GVSet(GV_MTG_SELL_FLOAT, flt_sell);
   GVSet(GV_MTG_DAILY_VOLUME, daily_trade_volume);
   double atr = GetAtrM5();
   if(atr > 0.0) GVSet(GV_MTG_ATR, atr);
   GVSet(GV_MTG_ENABLED, g_strategy_enabled ? 1 : 0);
   GVSet(GV_MTG_BUY_ENABLED, g_side[SIDE_BUY].enabled ? 1 : 0);
   GVSet(GV_MTG_SELL_ENABLED, g_side[SIDE_SELL].enabled ? 1 : 0);
}

void PublishStoplossEvent(SideId side, double loss)
{
   double seq = GVGet(GV_MTG_SL_SEQ, 0);
   GVSet(GV_MTG_SL_TIME, (double)TimeCurrent());
   GVSet(GV_MTG_SL_SIDE, (double)side);
   GVSet(GV_MTG_SL_LOSS, loss);
   GVSet(GV_MTG_SL_SEQ, seq + 1.0);
}

void ResetStoplossEvents()
{
   g_sl_event_count = 0;
   g_stoploss_text = "None";
   GVSet(GV_MTG_SL_TIME, 0);
   GVSet(GV_MTG_SL_SIDE, 0);
   GVSet(GV_MTG_SL_LOSS, 0);
   GVSet(GV_MTG_SL_SEQ, 0);
}

void BuildStoplossText()
{
   if(g_sl_event_count <= 0) {
      g_stoploss_text = "None";
      return;
   }

   string text = "";
   for(int i = 0; i < g_sl_event_count; i++) {
      string side = (g_sl_events[i].side == SIDE_BUY) ? "BUY" : "SELL";
      double loss = MathAbs(g_sl_events[i].loss);
      string line = TimeToString(g_sl_events[i].time, TIME_SECONDS) + " " + side + " -$" + DoubleToString(loss, 2);
      if(i < g_sl_event_count - 1) line += "\n";
      text += line;
   }
   g_stoploss_text = text;
}

void AddStoplossEvent(SideId side, double loss)
{
   StoplossEvent ev;
   ev.time = TimeCurrent();
   ev.side = side;
   ev.loss = loss;

   if(g_sl_event_count < MAX_SL_EVENTS) {
      g_sl_events[g_sl_event_count] = ev;
      g_sl_event_count++;
   } else {
      for(int i = 1; i < MAX_SL_EVENTS; i++) g_sl_events[i - 1] = g_sl_events[i];
      g_sl_events[MAX_SL_EVENTS - 1] = ev;
      g_sl_event_count = MAX_SL_EVENTS;
   }

   BuildStoplossText();
   PublishStoplossEvent(side, loss);
   DingNotify("STOPLOSS", SideToStr(side), loss, loss);
}

bool CanTradeNow(string &reason)
{
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED)) {
      reason = "Trade not allowed";
      return false;
   }
   if(!AccountInfoInteger(ACCOUNT_TRADE_ALLOWED)) {
      reason = "Account trade disabled";
      return false;
   }
   if(!AccountInfoInteger(ACCOUNT_TRADE_EXPERT)) {
      reason = "AutoTrading disabled";
      return false;
   }
   if(!MQLInfoInteger(MQL_TRADE_ALLOWED)) {
      reason = "EA trade disabled in props";
      return false;
   }
   return true;
}

void ProcessRealPhase(ulong now_ms)
{
   for(int i = 0; i < SIDE_COUNT; i++) UpdateSideState((SideId)i, g_snap[i]);

   double total_float = g_snap[SIDE_BUY].profit + g_snap[SIDE_SELL].profit;
   if(!g_global_sl_triggered && InpStratMaxLoss > 0.0 && total_float <= -InpStratMaxLoss) {
      DingNotify("GLOBAL_STOPLOSS", "-", total_float, total_float);
      TriggerGlobalStop("Global StopLoss");
   }

   for(int i = 0; i < SIDE_COUNT; i++) EvaluateSide((SideId)i);
   for(int i = 0; i < SIDE_COUNT; i++) DispatchSideAction((SideId)i, now_ms);
}

double GetAtrM5()
{
   if(g_atr_handle == INVALID_HANDLE) return -1.0;
   double buf[];
   if(CopyBuffer(g_atr_handle, 0, 1, 1, buf) <= 0) return -1.0;
   return buf[0];
}

int GetUtcMinutes()
{
   MqlDateTime dt; TimeToStruct(TimeGMT(), dt);
   return dt.hour * 60 + dt.min;
}

bool IsRiskWindowUTC()
{
   if(!InpRiskWindowEnable) return false;
   int now_min = GetUtcMinutes();
   int start_min = InpRiskStartMinUTC;
   int end_min = InpRiskEndMinUTC;
   if(start_min == end_min) return true;
   if(start_min < end_min) return (now_min >= start_min && now_min < end_min);
   return (now_min >= start_min || now_min < end_min);
}

int GetBjtMinutes()
{
   MqlDateTime dt;
   TimeToStruct(TimeGMT() + 8 * 3600, dt);
   return dt.hour * 60 + dt.min;
}

bool IsMinuteInRange(const int now_min, const int start_min, const int end_min)
{
   if(start_min == end_min) return true;
   if(start_min < end_min) return (now_min >= start_min && now_min < end_min);
   return (now_min >= start_min || now_min < end_min);
}

int GetMartiProfileByBjt(const int now_min)
{
   if(IsMinuteInRange(now_min, 12 * 60, 18 * 60)) return 1; // 12:00-18:00
   if(IsMinuteInRange(now_min, 22 * 60, 3 * 60))  return 2; // 22:00-03:00
   return 0;
}

int GetActiveMaxLayersReal()
{
   int profile = GetMartiProfileByBjt(GetBjtMinutes());
   return (profile == 1) ? 7 : 8;
}

double GetAddMultiplierByProfile(const int profile, const int existing_count)
{
   if(profile == 1) {
      return (existing_count <= 3) ? 2.5 : 2.0;
   }
   if(profile == 2) return 1.8;
   return 2.0;
}

double CalcAddVolumeReal(const int existing_count)
{
   double vol = InpLotBase;
   if(existing_count <= 0) return NormalizeVolume(vol);

   int profile = GetMartiProfileByBjt(GetBjtMinutes());
   for(int c = 1; c <= existing_count; c++) {
      vol *= GetAddMultiplierByProfile(profile, c);
   }
   return NormalizeVolume(vol);
}

bool IsSpreadAllowed(string &reason)
{
   if(InpMaxSpreadPoints <= 0) return true;
   int spread = (int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   if(spread > InpMaxSpreadPoints) {
      reason = StringFormat("Spread too high: %d", spread);
      return false;
   }
   return true;
}

// <-- NEW FUNCTION: IsFirstEntryAllowedByKC
// Description: Checks first entry condition based on M1 Keltner Channel
bool IsFirstEntryAllowedByKC(SideId side, string &reason)
{
   if(g_kc_handle == INVALID_HANDLE) {
      reason = "KC handle invalid";
      return false;
   }

   if(BarsCalculated(g_kc_handle) < 2) {
      reason = "KC data not ready";
      return false;
   }

   // Buffers: 1=InnerUpper, 2=InnerLower
   double inner_upper_buf[], inner_lower_buf[];
   if(CopyBuffer(g_kc_handle, 1, 1, 1, inner_upper_buf) <= 0) {
      reason = "Copy KC Upper failed";
      return false;
   }
   if(CopyBuffer(g_kc_handle, 2, 1, 1, inner_lower_buf) <= 0) {
      reason = "Copy KC Lower failed";
      return false;
   }

   double inner_up = inner_upper_buf[0];
   double inner_lo = inner_lower_buf[0];

   if(inner_up <= 0 || inner_lo <= 0 || inner_up <= inner_lo) {
      reason = "Invalid KC band values";
      return false;
   }

   // Get close price of the last closed M1 bar
   double close_prices[];
   if(CopyClose(_Symbol, PERIOD_M1, 1, 1, close_prices) <= 0) {
      reason = "Copy M1 Close failed";
      return false;
   }
   double price = close_prices[0];

   // Entry Logic
   if(price >= inner_lo && price <= inner_up) {
      return true; // Inside inner channel, both sides allowed
   }

   if(price > inner_up) { // Above inner channel
      if(side == SIDE_BUY) return true;
      reason = "Above inner upper band, SELL disabled";
      return false;
   }

   if(price < inner_lo) { // Below inner channel
      if(side == SIDE_SELL) return true;
      reason = "Below inner lower band, BUY disabled";
      return false;
   }

   reason = "KC logic fallthrough";
   return false;
}


void LogBlock(const string &tag, const string &reason, SideId side)
{
   if(false) {
      string s = (side == SIDE_BUY) ? "BUY" : "SELL";
      Print(StringFormat("MTG_BLOCK[%s] %s reason=%s", tag, s, reason));
   }
}

string SideToStr(SideId side)
{
   if(side == SIDE_BUY) return "BUY";
   if(side == SIDE_SELL) return "SELL";
   return "-";
}

bool IsRetcodeSuccess(int retcode)
{
   return (retcode == TRADE_RETCODE_DONE ||
           retcode == TRADE_RETCODE_DONE_PARTIAL ||
           retcode == TRADE_RETCODE_PLACED);
}

double GetDynamicDist()
{
   double atr = GetAtrM5();
   if(atr <= 0.0) return InpDist;
   double dist = atr * 0.3;
   double min_dist = MathMax(InpDist, InpAtrDistMin);
   double max_dist = MathMax(min_dist, InpAtrDistMax);
   if(dist < min_dist) dist = min_dist;
   if(dist > max_dist) dist = max_dist;
   return dist;
}

double GetEntryBasePrice(SideId side)
{
   if(g_side[side].last_entry_price > 0.0) return g_side[side].last_entry_price;
   return g_snap[side].last_open_price;
}

bool HasAddSignalNow(SideId side)
{
   double base = GetEntryBasePrice(side);
   if(base <= 0.0) return false;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   double dist = GetDynamicDist();
   if(g_cfg[side].type == ORDER_TYPE_BUY)
      return (base - ask >= dist);
   return (bid - base >= dist);
}

void UpdateDailyRealized()
{
   HistorySelect(iTime(_Symbol, PERIOD_D1, 0), TimeCurrent());
   daily_realized_buy = 0.0;
   daily_realized_sell = 0.0;
   daily_realized_total = 0.0;
   daily_trade_volume = 0.0;
   for(int i = 0; i < HistoryDealsTotal(); i++) {
      ulong t = HistoryDealGetTicket(i);
      if(t > 0) {
         double p = HistoryDealGetDouble(t, DEAL_PROFIT) + HistoryDealGetDouble(t, DEAL_SWAP) + HistoryDealGetDouble(t, DEAL_COMMISSION);
         long m = HistoryDealGetInteger(t, DEAL_MAGIC);
         if(m == InpMagicBuy) daily_realized_buy += p;
         else if(m == InpMagicSell) daily_realized_sell += p;
         if(m == InpMagicBuy || m == InpMagicSell) daily_trade_volume += HistoryDealGetDouble(t, DEAL_VOLUME);
      }
   }
   daily_realized_total = daily_realized_buy + daily_realized_sell;
}

void CheckNewDay()
{
   MqlDateTime dt; TimeCurrent(dt);
   if(day_of_year != dt.day_of_year) {
      day_of_year = dt.day_of_year;
      daily_realized_buy = 0.0;
      daily_realized_sell = 0.0;
      daily_realized_total = 0.0;
      daily_trade_volume = 0.0;
      g_need_realized_update = true;
      daily_stoploss_count = 0;
      ResetStoplossEvents();
      for(int i = 0; i < SIDE_COUNT; i++) { g_side[i].sl_triggered = false; g_layer5_notified[i] = false; }
   }
}

void CheckDailyReport()
{
   datetime now_gmt = TimeGMT();
   MqlDateTime dt; TimeToStruct(now_gmt + 8 * 3600, dt);
   if(g_report_day_cn != dt.day_of_year) {
      g_report_day_cn = dt.day_of_year;
      g_report_morning_sent = false;
      g_report_evening_sent = false;
   }
   double daily_pnl = daily_realized_total + g_snap[SIDE_BUY].profit + g_snap[SIDE_SELL].profit;
   if(dt.hour == 10 && dt.min == 0 && !g_report_morning_sent) {
      g_report_morning_sent = true;
      DingNotify("DAILY_REPORT_AM", "-", daily_pnl, 0.0);
   }
   if(dt.hour == 22 && dt.min == 0 && !g_report_evening_sent) {
      g_report_evening_sent = true;
      DingNotify("DAILY_REPORT_PM", "-", daily_pnl, 0.0);
   }
}

bool SendOpen(SideId side, double volume, const string &comment)
{
   if(volume <= 0.0) return false;

   string reason;
   if(!CanTradeNow(reason)) {
      last_action_msg = reason;
      LogBlock("trade", reason, side);
      return false;
   }

   trade.SetExpertMagicNumber(g_cfg[side].magic);
   trade.SetDeviationInPoints(InpSlippagePoints);

   bool ok = false;
   if(g_cfg[side].type == ORDER_TYPE_BUY)
      ok = trade.Buy(volume, _Symbol, 0.0, 0.0, 0.0, comment);
   else
      ok = trade.Sell(volume, _Symbol, 0.0, 0.0, 0.0, comment);

   if(!ok) {
      last_action_msg = StringFormat("OrderSend fail(%d)", trade.ResultRetcode());
      return false;
   }

   last_action_msg = StringFormat("OPEN: %.2f lots", volume);
   return true;
}

bool SendCloseAll(SideId side)
{
   bool sent = false;
   string reason;
   if(!CanTradeNow(reason)) {
      last_action_msg = reason;
      LogBlock("trade", reason, side);
      return false;
   }

   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != g_cfg[side].magic) continue;

      trade.SetExpertMagicNumber(g_cfg[side].magic);
      if(trade.PositionClose(ticket)) {
         sent = true;
      } else {
         double vol = PositionGetDouble(POSITION_VOLUME);
      }
   }
   if(sent) last_action_msg = "Closing positions...";
   return sent;
}

void QueueSideAction(SideId side, SideAction action)
{
   if(action == SIDE_ACTION_CLOSE) {
      g_side[side].pending = SIDE_ACTION_CLOSE;
      g_side[side].state = SIDE_STATE_CLOSING;
      g_side[side].expected_count = 0;
      return;
   }
   if(g_side[side].pending == SIDE_ACTION_CLOSE || g_side[side].state == SIDE_STATE_CLOSING) return;
   g_side[side].pending = action;
}

void UpdateSideState(SideId side, const SideSnapshot &snap)
{
   if(g_side[side].expected_count > 0 && snap.count >= g_side[side].expected_count)
      g_side[side].expected_count = 0;

   if(g_side[side].expected_count > 0 && snap.count == 0 && g_side[side].inflight == SIDE_ACTION_NONE) {
      g_side[side].expected_count = 0;
   }

   if(g_side[side].expected_count > 0 && g_side[side].inflight == SIDE_ACTION_NONE) {
      ulong now_ms = GetTickCount();
      if(now_ms - g_side[side].last_send_ms > (ulong)InpInflightTimeoutMs)
         g_side[side].expected_count = 0;
   }

   if(snap.count == 0) {
      if(g_side[side].expected_count == 0 &&
         g_side[side].state != SIDE_STATE_OPENING &&
         g_side[side].state != SIDE_STATE_ADDING) {
         g_side[side].last_entry_price = 0.0;
         g_side[side].last_entry_time_msc = 0;
      }
   } else {
      if(snap.last_time > g_side[side].last_entry_time_msc) {
         g_side[side].last_entry_time_msc = snap.last_time;
         g_side[side].last_entry_price = snap.last_open_price;
      }
   }

   if(g_side[side].state == SIDE_STATE_CLOSING) {
      if(snap.count == 0) {
         g_side[side].state = SIDE_STATE_COOLING;
         g_side[side].cooldown_until = TimeCurrent() + InpCooldownSec;
         g_side[side].sl_triggered = false;
      }
      return;
   }

   if(g_side[side].state == SIDE_STATE_COOLING) {
      if(TimeCurrent() >= g_side[side].cooldown_until) g_side[side].state = SIDE_STATE_IDLE;
      return;
   }

   if((g_side[side].state == SIDE_STATE_OPENING || g_side[side].state == SIDE_STATE_ADDING) &&
      g_side[side].inflight == SIDE_ACTION_NONE) {
      g_side[side].state = SIDE_STATE_IDLE;
   }
}

void EvaluateSide(SideId side)
{
   int active_max_layers = GetActiveMaxLayersReal();
   if(g_side[side].state == SIDE_STATE_CLOSING) {
      LogBlock("closing", "state closing", side);
      QueueSideAction(side, SIDE_ACTION_CLOSE);
      return;
   }

   if(g_side[side].state == SIDE_STATE_COOLING) {
      LogBlock("cooling", "cooldown", side);
      return;
   }

   if(g_snap[side].count > 0) {
      if(g_snap[side].count >= active_max_layers && !g_layer5_notified[side]) {
         g_layer5_notified[side] = true;
      }

      double target = InpTP_Money_All;
      if(g_snap[side].count == 1) target = InpTP_Money_L1;
      else if(g_snap[side].count == 2) target = InpTP_Money_L2;

      if(g_snap[side].profit >= target) {
         last_action_msg = StringFormat("TP hit: $%.1f", g_snap[side].profit);
         QueueSideAction(side, SIDE_ACTION_CLOSE);
         return;
      }

      if(g_snap[side].profit <= -InpStratMaxLoss) {
         last_action_msg = StringFormat("SL hit: $%.1f", g_snap[side].profit);
         if(!g_side[side].sl_triggered) {
            daily_stoploss_count++;
            g_side[side].sl_triggered = true;
            AddStoplossEvent(side, g_snap[side].profit);
         }
         QueueSideAction(side, SIDE_ACTION_CLOSE);
         TriggerGlobalStop("Side StopLoss");
         return;
      }
   }

   if(g_side[side].expected_count > 0 && g_snap[side].count < g_side[side].expected_count) {
      LogBlock("sync", "waiting expected_count", side);
      return;
   }

   if(!g_strategy_enabled || !g_side[side].enabled) {
      LogBlock("disabled", "strategy/buy/sell disabled", side);
      return;
   }

   if(g_snap[side].count == 0) {
      if(InpRiskWindowEnable && IsRiskWindowUTC()) {
         last_action_msg = "Risk window, no new entry";
         return;
      }
      string reason;
      if(!IsSpreadAllowed(reason)) {
         last_action_msg = reason;
         LogBlock("spread", reason, side);
         return;
      }
      // <-- MODIFIED: Call IsFirstEntryAllowedByKC instead of IsFirstEntryAllowedByRP
      if(!IsFirstEntryAllowedByKC(side, reason)) {
         last_action_msg = reason;
         LogBlock("kc", reason, side); // <-- MODIFIED: Log tag
         return;
      }
      QueueSideAction(side, SIDE_ACTION_OPEN);
      return;
   }

   if(g_snap[side].count < active_max_layers) {
      if(HasAddSignalNow(side)) {
         string reason;
         if(!IsSpreadAllowed(reason)) {
            last_action_msg = reason;
            return;
         }
         last_action_msg = StringFormat("Adding L%d", g_snap[side].count + 1);
         QueueSideAction(side, SIDE_ACTION_ADD);
      }
   }
}

void DispatchSideAction(SideId side, ulong now_ms)
{
   int active_max_layers = GetActiveMaxLayersReal();
   if(g_side[side].inflight != SIDE_ACTION_NONE) {
      if(now_ms - g_side[side].inflight_ms < (ulong)InpInflightTimeoutMs) return;
      g_side[side].inflight = SIDE_ACTION_NONE;
   }

   if(now_ms < g_side[side].backoff_until_ms) return;

   if(g_side[side].pending == SIDE_ACTION_NONE) {
      if(g_side[side].state == SIDE_STATE_CLOSING && g_snap[side].count > 0) {
         if(now_ms - g_side[side].last_send_ms >= (ulong)InpCloseRetryMs)
            g_side[side].pending = SIDE_ACTION_CLOSE;
      } else {
         return;
      }
   }

   if(now_ms - g_side[side].last_send_ms < (ulong)InpMinSendIntervalMs) return;

   bool sent = false;
   SideAction action = g_side[side].pending;

   if(action == SIDE_ACTION_CLOSE) {
      if(g_snap[side].count == 0) {g_side[side].pending = SIDE_ACTION_NONE;
         return;
      }
      sent = SendCloseAll(side);
      if(sent) {
         g_side[side].state = SIDE_STATE_CLOSING;
         g_side[side].expected_count = 0;
      }
   } else if(action == SIDE_ACTION_OPEN) {
      if(g_snap[side].count > 0) {g_side[side].pending = SIDE_ACTION_NONE;
         return;
      }
      if(!TryAcquireOrderGuard(side, action)) {
         g_side[side].backoff_until_ms = now_ms + (ulong)InpFailBackoffMs;
         return;
      }
      double vol = NormalizeVolume(InpLotBase);
      sent = SendOpen(side, vol, "Mtg L1");
      if(sent) {
         g_side[side].state = SIDE_STATE_OPENING;
         g_side[side].expected_count = g_snap[side].count + 1;
      }
   } else if(action == SIDE_ACTION_ADD) {
      if(g_snap[side].count <= 0 || g_snap[side].count >= active_max_layers) {
         g_side[side].pending = SIDE_ACTION_NONE;
         return;
      }
      if(!HasAddSignalNow(side)) {
         g_side[side].pending = SIDE_ACTION_NONE;
         return;
      }
      if(!TryAcquireOrderGuard(side, action)) {
         g_side[side].backoff_until_ms = now_ms + (ulong)InpFailBackoffMs;
         return;
      }
      double vol = CalcAddVolumeReal(g_snap[side].count);
      sent = SendOpen(side, vol, "Mtg Add");
      if(sent) {
         g_side[side].state = SIDE_STATE_ADDING;
         g_side[side].expected_count = g_snap[side].count + 1;
      }
   }

   if(!sent) {
      g_side[side].backoff_until_ms = now_ms + (ulong)InpFailBackoffMs;
      return;
   }

   g_side[side].inflight = action;
   g_side[side].inflight_ms = now_ms;
   g_side[side].last_send_ms = now_ms;
   g_side[side].pending = SIDE_ACTION_NONE;
}

void ProcessCore()
{
   ulong now_ms = GetTickCount();
   if(now_ms - g_last_core_ms < (ulong)g_logic_interval_ms) return;
   g_last_core_ms = now_ms;

   SyncControlFlags();
   PollControlCommands(now_ms);

   CheckNewDay();

   if(g_need_realized_update && now_ms - g_last_realized_update_ms >= (ulong)InpRealizedUpdateMinMs) {
      UpdateDailyRealized();
      g_need_realized_update = false;
      g_last_realized_update_ms = now_ms;
   }

   UpdateSnapshots();

   for(int i = 0; i < SIDE_COUNT; i++) {
      if(g_snap[i].count == 0) {
         g_layer5_notified[i] = false;
      }
   }

   ProcessRealPhase(now_ms);

   PublishMetrics(now_ms);
}

// ==========================================
// Module: Chart Panel (No DLL)
// ==========================================
// ... [Panel code is unchanged and preserved] ...
void PanelDelete()
{
   int total = ObjectsTotal(0, -1, -1);
   for(int i = total - 1; i >= 0; i--) {
      string obj = ObjectName(0, i);
      if(StringFind(obj, g_panel_prefix) == 0) ObjectDelete(0, obj);
   }
   g_panel_ready = false;
}

void PanelSetLabelEx(const string name,int x,int y,const string text,color clr,int font_size)
{
   bool exists = (ObjectFind(0,name) >= 0);
   if(!exists) ObjectCreate(0,name,OBJ_LABEL,0,0,0);

   if(!exists || ObjectGetInteger(0,name,OBJPROP_CORNER) != CORNER_LEFT_UPPER)
      ObjectSetInteger(0,name,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   if(!exists || ObjectGetInteger(0,name,OBJPROP_XDISTANCE) != x)
      ObjectSetInteger(0,name,OBJPROP_XDISTANCE,x);
   if(!exists || ObjectGetInteger(0,name,OBJPROP_YDISTANCE) != y)
      ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y);
   if(!exists || ObjectGetInteger(0,name,OBJPROP_COLOR) != clr)
      ObjectSetInteger(0,name,OBJPROP_COLOR,clr);
   if(!exists || ObjectGetInteger(0,name,OBJPROP_FONTSIZE) != font_size)
      ObjectSetInteger(0,name,OBJPROP_FONTSIZE,font_size);
   if(!exists || ObjectGetString(0,name,OBJPROP_TEXT) != text)
      ObjectSetString(0,name,OBJPROP_TEXT,text);
}

void PanelSetLabelPair(const string prefix,const string suffix,int x_key,int x_val,int y,
                       const string key,const string val,color key_clr,color val_clr,int font_size)
{
   string name_k = prefix + suffix + "_K";
   string name_v = prefix + suffix + "_V";
   PanelSetLabelEx(name_k, x_key, y, key, key_clr, font_size);
   PanelSetLabelEx(name_v, x_val, y, val, val_clr, font_size);
}

void PanelSetLabel(const string name,int x,int y,const string text,color clr)
{
   PanelSetLabelEx(name, x, y, text, clr, InpPanelFontSize);
}

void PanelSetButton(const string name,int x,int y,int w,int h,const string text,color clr)
{
   if(ObjectFind(0,name) < 0) ObjectCreate(0,name,OBJ_BUTTON,0,0,0);
   ObjectSetInteger(0,name,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,name,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,name,OBJPROP_XSIZE,w);
   ObjectSetInteger(0,name,OBJPROP_YSIZE,h);
   ObjectSetInteger(0,name,OBJPROP_COLOR,clr);
   ObjectSetInteger(0,name,OBJPROP_BGCOLOR,PanelButtonBg(name));
   ObjectSetInteger(0,name,OBJPROP_FONTSIZE,InpPanelFontSize);
   ObjectSetString(0,name,OBJPROP_TEXT,text);
}

void PanelSetRect(const string name,int x,int y,int w,int h,color border,color bg,bool back)
{
   if(ObjectFind(0,name) < 0) ObjectCreate(0,name,OBJ_RECTANGLE_LABEL,0,0,0);
   ObjectSetInteger(0,name,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,name,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,name,OBJPROP_XSIZE,w);
   ObjectSetInteger(0,name,OBJPROP_YSIZE,h);
   ObjectSetInteger(0,name,OBJPROP_COLOR,border);
   ObjectSetInteger(0,name,OBJPROP_BGCOLOR,bg);
   ObjectSetInteger(0,name,OBJPROP_BACK,back);
}

color PanelButtonBg(const string name)
{
   if(StringFind(name,"BTN_PANIC") >= 0) return C_PANIC_BG;
   return C_BTN_BG;
}

void FlashButton(const string name, ulong now_ms)
{
   if(ObjectFind(0,name) < 0) return;
   ObjectSetInteger(0,name,OBJPROP_BGCOLOR,clrGray);
   g_btn_flash_name = name;
   g_btn_flash_until = now_ms + 120;
}

void UpdateButtonFlash(ulong now_ms)
{
   if(g_btn_flash_until == 0) return;
   if(now_ms < g_btn_flash_until) return;
   if(StringLen(g_btn_flash_name) == 0) { g_btn_flash_until = 0; return; }
   if(ObjectFind(0,g_btn_flash_name) >= 0) {
      ObjectSetInteger(0,g_btn_flash_name,OBJPROP_BGCOLOR,PanelButtonBg(g_btn_flash_name));
   }
   g_btn_flash_until = 0;
   g_btn_flash_name = "";
}

void PanelCreate()
{
   if(!InpChartPanel) return;
   PanelDelete();

   int x = InpPanelX;
   int y = InpPanelY;
   int lh = InpPanelFontSize + 10;
   int left = x + 16;
   int right = x + 520;
   int left_w = 470;
   int right_w = 210;

   int top_y = y + lh*2 + 6;
   int top_h = lh*4 + 12;
   int progress_y = top_y + top_h + 8;
   int progress_h = lh*2 + 16;
   int detail_y = progress_y + progress_h + 8;
   int detail_h = lh*10 + 12;
   int event_y = detail_y + detail_h + 8;
   int event_h = lh*4 + 12;

   int sum_y = top_y;
   int sum_h = lh*6 + 12;
   int act_y = sum_y + sum_h + 8;
   int act_h = 190;

   int bg_h = (event_y + event_h) - (y - 6) + 6;

   PanelSetRect(g_panel_prefix+"BG", x-6, y-6, 760, bg_h, C_BORDER, C_BG, false);

   PanelSetRect(g_panel_prefix+"BG_TOP", left-8, top_y, left_w, top_h, C_BORDER, C_BG, true);
   PanelSetRect(g_panel_prefix+"BG_PROGRESS", left-8, progress_y, left_w, progress_h, C_BORDER, C_BG, true);
   PanelSetRect(g_panel_prefix+"BG_DETAIL", left-8, detail_y, left_w, detail_h, C_BORDER, C_BG, true);
   PanelSetRect(g_panel_prefix+"BG_EVENT", left-8, event_y, left_w, event_h, C_BORDER, C_BG, true);

   PanelSetRect(g_panel_prefix+"BG_SUM", right-8, sum_y, right_w, sum_h, C_BORDER, C_BG, true);
   PanelSetRect(g_panel_prefix+"BG_ACT", right-8, act_y, right_w, act_h, C_BORDER, C_BG, true);

   PanelSetLabelEx(g_panel_prefix+"TITLE", left, y, "MTG-Cent KC EA", C_TEXT_MAIN, InpPanelFontSize + 3);
   PanelSetLabel(g_panel_prefix+"SUB", left, y+lh, "", C_TEXT_SUB);

   PanelSetLabel(g_panel_prefix+"SEC_TOP", left, top_y + 2, "Account Summary", C_ACCENT);
   PanelSetLabel(g_panel_prefix+"SEC_PROGRESS", left, progress_y + 2, "Risk Progress", C_ACCENT);
   PanelSetLabel(g_panel_prefix+"SEC_DETAIL", left, detail_y + 2, "Strategy Status", C_ACCENT);
   PanelSetLabel(g_panel_prefix+"SEC_EVENT", left, event_y + 2, "Events", C_ACCENT);

   PanelSetLabel(g_panel_prefix+"SEC_SUM", right, sum_y + 2, "Summary", C_ACCENT);
   PanelSetLabel(g_panel_prefix+"SEC_ACT", right, act_y + 2, "Actions", C_ACCENT);

   int bar_x = left;
   int bar_y = progress_y + lh + 4;
   int bar_w = 320;
   PanelSetRect(g_panel_prefix+"VPROG_BG", bar_x, bar_y, bar_w, 12, C_BORDER, C_BTN_BG, true);
   PanelSetRect(g_panel_prefix+"VPROG_FILL", bar_x, bar_y, 0, 12, C_UP, C_UP, true);
   PanelSetLabelEx(g_panel_prefix+"PROG_TXT", bar_x + 90, bar_y - 2, "", C_TEXT_MAIN, InpPanelFontSize);

   int btn_gap = 8;
   int btn_w = 95;
   int btn_h = 26;
   int bx = right;
   int by = act_y + lh + 6;
   PanelSetButton(g_panel_prefix+"BTN_TOGGLE",    bx, by,                 btn_w*2+btn_gap, btn_h, "Toggle EA", C_TEXT_MAIN);
   PanelSetButton(g_panel_prefix+"BTN_CLOSE_BUY", bx, by+(btn_h+8),     btn_w, btn_h, "Close BUY", C_UP);
   PanelSetButton(g_panel_prefix+"BTN_CLOSE_SELL",bx+btn_w+btn_gap, by+(btn_h+8), btn_w, btn_h, "Close SELL", C_DN);
   PanelSetButton(g_panel_prefix+"BTN_PANIC",     bx, by+(btn_h+8)*2,     btn_w*2+btn_gap, btn_h+2, "PANIC STOP", C_DN);

   if(ObjectFind(0, g_panel_prefix+"BTN_OPEN_BUY") >= 0) ObjectDelete(0, g_panel_prefix+"BTN_OPEN_BUY");
   if(ObjectFind(0, g_panel_prefix+"BTN_OPEN_SELL") >= 0) ObjectDelete(0, g_panel_prefix+"BTN_OPEN_SELL");

   g_panel_ready = true;
}
void PanelUpdate()
{
   if(!InpChartPanel) return;
   if(!g_panel_ready) PanelCreate();
   if(!g_panel_ready) return;

   int x = InpPanelX;
   int y = InpPanelY;
   int lh = InpPanelFontSize + 10;
   int left = x + 16;
   int right = x + 520;

   int top_y = y + lh*2 + 6;
   int top_h = lh*4 + 12;
   int progress_y = top_y + top_h + 8;
   int progress_h = lh*2 + 16;
   int detail_y = progress_y + progress_h + 8;
   int detail_h = lh*9 + 12;
   int event_y = detail_y + detail_h + 8;

   int sum_y = top_y;

   int val_x = left + 150;
   int val_x_right = right + 90;

   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double equity  = AccountInfoDouble(ACCOUNT_EQUITY);
   double atr = GetAtrM5();

   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   int spread = (int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   double dist = GetDynamicDist();
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   if(point <= 0.0) point = 0.01;

   string status = g_strategy_enabled ? "ON" : "OFF";
   string buy_on = g_side[SIDE_BUY].enabled ? "ON" : "OFF";
   string sell_on = g_side[SIDE_SELL].enabled ? "ON" : "OFF";
   double real_float = g_snap[SIDE_BUY].profit + g_snap[SIDE_SELL].profit;
   double total_float = real_float;
   double day_net = daily_realized_total + real_float;
   int real_layers_buy = g_snap[SIDE_BUY].count;
   int real_layers_sell = g_snap[SIDE_SELL].count;

   string time_text = TimeToString(TimeCurrent(), TIME_DATE|TIME_SECONDS);
   PanelSetLabelEx(g_panel_prefix+"TITLE", left, y,
                   StringFormat("MTG-Cent KC EA | %s", _Symbol),
                   C_TEXT_MAIN, InpPanelFontSize + 3);
   PanelSetLabel(g_panel_prefix+"SUB", left, y+lh,
                 StringFormat("Symbol: %s | Time: %s", _Symbol, time_text), C_TEXT_SUB);

   int y_top = top_y + lh;
   PanelSetLabelPair(g_panel_prefix, "EQ", left, val_x, y_top,
                     "Equity", DoubleToString(equity, 2), C_TEXT_SUB, C_TEXT_MAIN, InpPanelFontSize + 2);
   PanelSetLabelPair(g_panel_prefix, "BAL", left, val_x, y_top + lh,
                     "Balance", DoubleToString(balance, 2), C_TEXT_SUB, C_TEXT_MAIN, InpPanelFontSize + 2);
   PanelSetLabelPair(g_panel_prefix, "DAY", left, val_x, y_top + lh*2,
                     "Day Net", DoubleToString(day_net, 2), C_TEXT_SUB, (day_net >= 0.0 ? C_UP : C_DN), InpPanelFontSize + 2);

   double loss_ratio = 0.0;
   if(InpStratMaxLoss > 0.0) {
      loss_ratio = MathMax(0.0, MathMin(1.0, MathAbs(total_float) / InpStratMaxLoss));
   }
   color prog_clr = (loss_ratio < 0.5 ? C_UP : (loss_ratio < 0.9 ? C_WARN : C_DN));
   int bar_y = progress_y + lh + 4;
   int bar_w = 320;
   int fill_w = (int)MathRound(bar_w * loss_ratio);
   if(ObjectFind(0,g_panel_prefix+"VPROG_FILL") >= 0) {
      long cur_w = ObjectGetInteger(0,g_panel_prefix+"VPROG_FILL", OBJPROP_XSIZE);
      if(cur_w != fill_w)
         ObjectSetInteger(0,g_panel_prefix+"VPROG_FILL", OBJPROP_XSIZE, fill_w);
      long cur_bg = ObjectGetInteger(0,g_panel_prefix+"VPROG_FILL", OBJPROP_BGCOLOR);
      if(cur_bg != prog_clr)
         ObjectSetInteger(0,g_panel_prefix+"VPROG_FILL", OBJPROP_BGCOLOR, prog_clr);
      long cur_fg = ObjectGetInteger(0,g_panel_prefix+"VPROG_FILL", OBJPROP_COLOR);
      if(cur_fg != prog_clr)
         ObjectSetInteger(0,g_panel_prefix+"VPROG_FILL", OBJPROP_COLOR, prog_clr);
   }
   PanelSetLabelEx(g_panel_prefix+"PROG_TXT", left + 90, bar_y - 2,
                   StringFormat("%.1f%% / $%.0f", loss_ratio*100.0, InpStratMaxLoss),
                   C_TEXT_MAIN, InpPanelFontSize);

   int y_det = detail_y + lh;
   string phase_text = g_strategy_enabled ? "Running" : "Stopped";
   PanelSetLabelPair(g_panel_prefix, "MODE", left, val_x, y_det,
                     "Phase", phase_text, C_TEXT_SUB, C_ACCENT, InpPanelFontSize);
   PanelSetLabelPair(g_panel_prefix, "ATR", left, val_x, y_det + lh*2,
                     "ATR(14)", DoubleToString(atr, 2), C_TEXT_SUB, C_TEXT_MAIN, InpPanelFontSize);
   PanelSetLabelPair(g_panel_prefix, "DIST", left, val_x, y_det + lh*3,
                     "Add Distance", DoubleToString(dist, 2), C_TEXT_SUB, C_TEXT_MAIN, InpPanelFontSize);
   PanelSetLabelPair(g_panel_prefix, "RFLT", left, val_x, y_det + lh*4,
                     "Real Float", DoubleToString(real_float, 2), C_TEXT_SUB, (real_float>=0.0?C_UP:C_DN), InpPanelFontSize);
   PanelSetLabelPair(g_panel_prefix, "VFLT", left, val_x, y_det + lh*5,
                     "Total Float", DoubleToString(total_float, 2), C_TEXT_SUB, (total_float>=0.0?C_UP:C_DN), InpPanelFontSize);
   PanelSetLabelPair(g_panel_prefix, "LAYR", left, val_x, y_det + lh*6,
                     "Layers", StringFormat("Real B/S %d/%d", real_layers_buy, real_layers_sell),
                     C_TEXT_SUB, C_TEXT_MAIN, InpPanelFontSize);

   string next_buy = "-";
   if(g_side[SIDE_BUY].last_entry_price > 0.0) {
      double next_price = g_side[SIDE_BUY].last_entry_price - dist;
      double gap = MathAbs(SymbolInfoDouble(_Symbol, SYMBOL_BID) - next_price) / point;
      next_buy = StringFormat("%s(>%.0fp)", DoubleToString(next_price, digits), gap);
   }
   string next_sell = "-";
   if(g_side[SIDE_SELL].last_entry_price > 0.0) {
      double next_price = g_side[SIDE_SELL].last_entry_price + dist;
      double gap = MathAbs(next_price - SymbolInfoDouble(_Symbol, SYMBOL_ASK)) / point;
      next_sell = StringFormat("%s(>%.0fp)", DoubleToString(next_price, digits), gap);
   }
   PanelSetLabelPair(g_panel_prefix, "NEXT", left, val_x, y_det + lh*7,
                     "Next Add", StringFormat("B: %s | S: %s", next_buy, next_sell),
                     C_TEXT_SUB, C_TEXT_MAIN, InpPanelFontSize);

   int y_evt = event_y + lh;
   string sl_last = "-";
   if(g_sl_event_count > 0) {
      StoplossEvent ev = g_sl_events[g_sl_event_count - 1];
      string s = (ev.side == SIDE_BUY ? "B" : "S");
      sl_last = StringFormat("%s %.2f", s, MathAbs(ev.loss));
   }
   PanelSetLabelPair(g_panel_prefix, "EV1", left, val_x, y_evt,
                     "SL Count", IntegerToString(g_sl_event_count), C_TEXT_SUB, C_DN, InpPanelFontSize);
   PanelSetLabelPair(g_panel_prefix, "EV2", left, val_x, y_evt + lh,
                     "Last SL", sl_last, C_TEXT_SUB, C_TEXT_MAIN, InpPanelFontSize);
   PanelSetLabelPair(g_panel_prefix, "EV3", left, val_x, y_evt + lh*2,
                     "Last Action", (StringLen(last_action_msg)>0?last_action_msg:"-"), C_TEXT_SUB, C_TEXT_MAIN, InpPanelFontSize);

   PanelSetLabelPair(g_panel_prefix, "SUM1", right, val_x_right, sum_y + lh,
                     "Equity", DoubleToString(equity, 2), C_TEXT_SUB, C_TEXT_MAIN, InpPanelFontSize + 1);
   PanelSetLabelPair(g_panel_prefix, "SUM2", right, val_x_right, sum_y + lh*2,
                     "Balance", DoubleToString(balance, 2), C_TEXT_SUB, C_TEXT_MAIN, InpPanelFontSize + 1);
   PanelSetLabelPair(g_panel_prefix, "SUM3", right, val_x_right, sum_y + lh*3,
                     "Day Net", DoubleToString(day_net, 2), C_TEXT_SUB, (day_net>=0.0?C_UP:C_DN), InpPanelFontSize + 1);
   PanelSetLabelPair(g_panel_prefix, "SUM4", right, val_x_right, sum_y + lh*4,
                     "Real Float", DoubleToString(real_float, 2), C_TEXT_SUB, (real_float>=0.0?C_UP:C_DN), InpPanelFontSize + 1);}

void PanelHandleClick(const string name)
{
   ulong now_ms = GetTickCount();
   FlashButton(name, now_ms);

   if(name == g_panel_prefix+"BTN_TOGGLE") {
      ApplyControlAction(MTG_ACTION_TOGGLE);
   } else if(name == g_panel_prefix+"BTN_CLOSE_BUY") {
      ApplyControlAction(MTG_ACTION_CLOSE_BUY);
   } else if(name == g_panel_prefix+"BTN_CLOSE_SELL") {
      ApplyControlAction(MTG_ACTION_CLOSE_SELL);
   } else if(name == g_panel_prefix+"BTN_PANIC") {
      ApplyControlAction(MTG_ACTION_PANIC);
   }
}

// ==========================================
// Module: Event Handlers
// ==========================================
int OnInit()
{
   trade.SetAsyncMode(true);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetDeviationInPoints(InpSlippagePoints);

   InitSides();
   ResetStoplossEvents();
   InitControlGlobals();
   SyncControlFlags();
   g_strategy_enabled = true;
   g_side[SIDE_BUY].enabled = true;
   g_side[SIDE_SELL].enabled = true;
   GVSet(GV_MTG_ENABLED, 1);
   GVSet(GV_MTG_BUY_ENABLED, 1);
   GVSet(GV_MTG_SELL_ENABLED, 1);

   // <-- MODIFIED: Load Double_Keltner_Channel_TV on M1
   g_kc_handle = iCustom(_Symbol, PERIOD_M1, "Double_Keltner_Channel_TV");
   if(g_kc_handle == INVALID_HANDLE) {
      Print("Error creating handle for Double_Keltner_Channel_TV indicator. Make sure it is in the Indicators folder.");
   }

   g_atr_handle = iATR(_Symbol, PERIOD_M5, InpRealAtrPeriod);
   if(g_atr_handle == INVALID_HANDLE)
      Print("Error creating handle for ATR indicator.");

   ApplyPowerSave();
   MqlDateTime dt;
   TimeCurrent(dt);
   day_of_year = dt.day_of_year;
   UpdateDailyRealized();
   g_need_realized_update = false;

   g_timer_ms = ClampMs(g_ui_poll_ms, 50, 2000);
   EventSetMillisecondTimer(g_timer_ms);

   DingNotify("START", "-", 0.0, 0.0);
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   // <-- MODIFIED: Release Keltner Channel handle
   if(g_kc_handle != INVALID_HANDLE) {
      IndicatorRelease(g_kc_handle);
      g_kc_handle = INVALID_HANDLE;
   }
   if(g_atr_handle != INVALID_HANDLE) {
      IndicatorRelease(g_atr_handle);
      g_atr_handle = INVALID_HANDLE;
   }
   PanelDelete();
}

void OnTick()
{
   ProcessCore();
}

void OnTimer()
{
   ulong now_ms = GetTickCount();
   UpdateButtonFlash(now_ms);
   ProcessCore();
   CheckDailyReport();
   if(InpChartPanel && now_ms - g_last_panel_ms >= (ulong)g_panel_update_ms) {
      g_last_panel_ms = now_ms;
      PanelUpdate();
   }
}

void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
{
   ulong now_ms = GetTickCount();

   int retcode = (int)result.retcode;
   if(retcode > 0 && !IsRetcodeSuccess(retcode)) {
      if(request.symbol == _Symbol) {
         SideId side = SIDE_COUNT;
         if(request.magic == InpMagicBuy) side = SIDE_BUY;
         else if(request.magic == InpMagicSell) side = SIDE_SELL;

         if(side != SIDE_COUNT && g_side[side].inflight != SIDE_ACTION_NONE) {
            g_side[side].inflight = SIDE_ACTION_NONE;
            g_side[side].inflight_ms = 0;
            g_side[side].backoff_until_ms = now_ms + (ulong)InpFailBackoffMs;
         }
      }
   }

   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;

   g_need_realized_update = true;
   
   string sym = HistoryDealGetString(trans.deal, DEAL_SYMBOL);
   if(sym != _Symbol) return;

   long magic = HistoryDealGetInteger(trans.deal, DEAL_MAGIC);
   SideId side = SIDE_COUNT;
   if(magic == InpMagicBuy) side = SIDE_BUY;
   else if(magic == InpMagicSell) side = SIDE_SELL;
   else return;

   int entry = (int)HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
   if(entry == DEAL_ENTRY_IN || entry == DEAL_ENTRY_INOUT) {
      g_side[side].last_entry_price = HistoryDealGetDouble(trans.deal, DEAL_PRICE);
      g_side[side].last_entry_time_msc = (long)HistoryDealGetInteger(trans.deal, DEAL_TIME_MSC);
   }

   if((entry == DEAL_ENTRY_IN || entry == DEAL_ENTRY_INOUT) &&
      (g_side[side].inflight == SIDE_ACTION_OPEN || g_side[side].inflight == SIDE_ACTION_ADD)) {
      g_side[side].inflight = SIDE_ACTION_NONE;
   }
   if((entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_INOUT) && g_side[side].inflight == SIDE_ACTION_CLOSE) {
      g_side[side].inflight = SIDE_ACTION_NONE;
   }
}

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   if(g_block_chart_event) return;
   if(id != CHARTEVENT_OBJECT_CLICK) return;
   PanelHandleClick(sparam);
}
//+------------------------------------------------------------------+
