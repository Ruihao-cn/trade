//+------------------------------------------------------------------+
//|                                 Double_Keltner_Channel_TV.mq5    |
//|                        Copyright 2026, Manus, www.manus.im       |
//|                                  GitHub: Ruihao-cn/trade          |
//+------------------------------------------------------------------+
//| Version 4.10 — Production-ready                                   |
//|------------------------------------------------------------------|
//| Features:                                                         |
//|   1. Double Keltner Channel aligned 100% with TradingView         |
//|      - Self-implemented EMA (seed = SMA of first N prices)        |
//|      - Self-implemented RMA/Wilder's MA for ATR (NOT using iATR)  |
//|   2. MTF Background Rectangle Box                                 |
//|      - M1 chart -> highlights current M5 bar's High/Low           |
//|      - M5 chart -> highlights current M15 bar's High/Low          |
//|   3. Candle Countdown Timer (MM:SS)                               |
//|      - Updates every second via EventSetTimer(1)                  |
//|      - Works even without incoming ticks                          |
//+------------------------------------------------------------------+
#property copyright "Copyright 2026, Manus, www.manus.im"
#property link      "https://www.manus.im"
#property version   "4.10"

#property indicator_chart_window
#property indicator_buffers 8
#property indicator_plots   5

//--- Plot 1: Middle Line (Orange, Solid)
#property indicator_label1  "Mid Line"
#property indicator_type1   DRAW_LINE
#property indicator_color1  clrOrange
#property indicator_style1  STYLE_SOLID
#property indicator_width1  1

//--- Plot 2: Inner Upper Band (DeepSkyBlue, Solid)
#property indicator_label2  "Inner Upper"
#property indicator_type2   DRAW_LINE
#property indicator_color2  clrDeepSkyBlue
#property indicator_style2  STYLE_SOLID
#property indicator_width2  1

//--- Plot 3: Inner Lower Band (DeepSkyBlue, Solid)
#property indicator_label3  "Inner Lower"
#property indicator_type3   DRAW_LINE
#property indicator_color3  clrDeepSkyBlue
#property indicator_style3  STYLE_SOLID
#property indicator_width3  1

//--- Plot 4: Outer Upper Band (DodgerBlue, Dashed)
#property indicator_label4  "Outer Upper"
#property indicator_type4   DRAW_LINE
#property indicator_color4  clrDodgerBlue
#property indicator_style4  STYLE_DASH
#property indicator_width4  1

//--- Plot 5: Outer Lower Band (DodgerBlue, Dashed)
#property indicator_label5  "Outer Lower"
#property indicator_type5   DRAW_LINE
#property indicator_color5  clrDodgerBlue
#property indicator_style5  STYLE_DASH
#property indicator_width5  1

//=====================================================================
//  INPUT PARAMETERS
//=====================================================================
input group                "=== Keltner Channel Settings ==="
input int                  MA_Period        = 50;           // MA Period (Middle Line)
input ENUM_MA_METHOD       MA_Method        = MODE_EMA;    // MA Method (EMA for TV alignment)
input ENUM_APPLIED_PRICE   Applied_Price    = PRICE_CLOSE; // Applied Price
input int                  ATR_Period       = 10;           // ATR Period (RMA)
input double               Multiplier_Inner = 2.75;        // Inner Channel Multiplier
input double               Multiplier_Outer = 3.75;        // Outer Channel Multiplier

input group                "=== UI Enhancements ==="
input bool                 Enable_MTF_Box   = true;         // Enable MTF Background Box
input color                Box_Color        = clrLightBlue; // MTF Box Color
input bool                 Enable_Countdown = true;         // Enable Candle Countdown
input color                Countdown_Color  = clrGray;      // Countdown Text Color
input int                  Countdown_FontSize = 10;         // Countdown Font Size

//=====================================================================
//  INDICATOR BUFFERS
//=====================================================================
//--- Visible buffers (index 0-4)
double MidBuffer[];
double InnerUpperBuffer[];
double InnerLowerBuffer[];
double OuterUpperBuffer[];
double OuterLowerBuffer[];

//--- Internal calculation buffers (index 5-7)
double TrBuffer[];
double AtrBuffer[];
double EmaBuffer[];

//=====================================================================
//  GLOBAL VARIABLES
//=====================================================================
const string OBJ_PREFIX = "DKC_TV_";   // Unified prefix for all chart objects
string       g_RectName;               // Rectangle object name
string       g_LabelName;              // Countdown label object name

//+------------------------------------------------------------------+
//| Custom indicator initialization function                         |
//+------------------------------------------------------------------+
int OnInit()
  {
//--- Validate MA_Method
   if(MA_Method != MODE_EMA)
     {
      Alert("Warning: This indicator is designed for EMA to match TradingView. "
            "Please set MA_Method to EMA.");
      return(INIT_FAILED);
     }

//--- Build object names
   g_RectName  = OBJ_PREFIX + "MTF_Box";
   g_LabelName = OBJ_PREFIX + "Countdown";

//--- Map visible indicator buffers
   SetIndexBuffer(0, MidBuffer,        INDICATOR_DATA);
   SetIndexBuffer(1, InnerUpperBuffer, INDICATOR_DATA);
   SetIndexBuffer(2, InnerLowerBuffer, INDICATOR_DATA);
   SetIndexBuffer(3, OuterUpperBuffer, INDICATOR_DATA);
   SetIndexBuffer(4, OuterLowerBuffer, INDICATOR_DATA);

//--- Map internal calculation buffers
   SetIndexBuffer(5, TrBuffer,  INDICATOR_CALCULATIONS);
   SetIndexBuffer(6, AtrBuffer, INDICATOR_CALCULATIONS);
   SetIndexBuffer(7, EmaBuffer, INDICATOR_CALCULATIONS);

//--- Set empty value for all visible plots
   for(int i = 0; i < 5; i++)
      PlotIndexSetDouble(i, PLOT_EMPTY_VALUE, EMPTY_VALUE);

//--- Set indicator short name and digits
   IndicatorSetString(INDICATOR_SHORTNAME,
      "DoubleKeltner_TV+(" + IntegerToString(MA_Period) + ","
      + IntegerToString(ATR_Period) + ")");
   IndicatorSetInteger(INDICATOR_DIGITS, _Digits);

//--- Start 1-second timer for countdown and box updates
   if(Enable_MTF_Box || Enable_Countdown)
      EventSetTimer(1);

   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| Custom indicator deinitialization function                       |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
//--- Kill the timer
   EventKillTimer();
//--- Delete all chart objects with our prefix
   ObjectsDeleteAll(0, OBJ_PREFIX);
  }

//+------------------------------------------------------------------+
//| Timer event handler — fires every 1 second                       |
//+------------------------------------------------------------------+
void OnTimer()
  {
   if(Enable_MTF_Box)   UpdateMtfBox();
   if(Enable_Countdown) UpdateCountdownLabel();
  }

//+------------------------------------------------------------------+
//| Custom indicator iteration function (OnCalculate)                |
//+------------------------------------------------------------------+
int OnCalculate(const int rates_total,
                const int prev_calculated,
                const datetime &time[],
                const double &open[],
                const double &high[],
                const double &low[],
                const double &close[],
                const long &tick_volume[],
                const long &volume[],
                const int &spread[])
  {
//=================================================================
//  KELTNER CHANNEL CALCULATION (unchanged from v3.10)
//=================================================================
   int min_bars = MathMax(MA_Period, ATR_Period) + 1;
   if(rates_total < min_bars)
      return(0);

   int limit;
   if(prev_calculated <= 0)
     {
      ArrayInitialize(TrBuffer,  0.0);
      ArrayInitialize(AtrBuffer, 0.0);
      ArrayInitialize(EmaBuffer, 0.0);
      limit = 1;
     }
   else
      limit = prev_calculated - 1;

   double ema_alpha = 2.0 / (MA_Period + 1.0);

//--- STEP 1: True Range
   for(int i = limit; i < rates_total; i++)
     {
      double hl  = high[i] - low[i];
      double hpc = MathAbs(high[i] - close[i - 1]);
      double lpc = MathAbs(low[i]  - close[i - 1]);
      TrBuffer[i] = MathMax(hl, MathMax(hpc, lpc));
     }

//--- STEP 2: RMA-based ATR
   int atr_seed_bar = ATR_Period;
   if(prev_calculated <= 0)
     {
      double sum_tr = 0.0;
      for(int j = 1; j <= ATR_Period; j++)
         sum_tr += TrBuffer[j];
      AtrBuffer[atr_seed_bar] = sum_tr / ATR_Period;
      for(int i = atr_seed_bar + 1; i < rates_total; i++)
         AtrBuffer[i] = (AtrBuffer[i - 1] * (ATR_Period - 1) + TrBuffer[i]) / ATR_Period;
     }
   else
     {
      for(int i = limit; i < rates_total; i++)
        {
         if(i <= atr_seed_bar) continue;
         AtrBuffer[i] = (AtrBuffer[i - 1] * (ATR_Period - 1) + TrBuffer[i]) / ATR_Period;
        }
     }

//--- STEP 3: EMA of Applied Price
   int ema_seed_bar = MA_Period - 1;
   if(prev_calculated <= 0)
     {
      double sum_price = 0.0;
      for(int j = 0; j < MA_Period; j++)
         sum_price += GetPrice(Applied_Price, j, open, high, low, close);
      EmaBuffer[ema_seed_bar] = sum_price / MA_Period;
      for(int i = ema_seed_bar + 1; i < rates_total; i++)
        {
         double price_i = GetPrice(Applied_Price, i, open, high, low, close);
         EmaBuffer[i] = price_i * ema_alpha + EmaBuffer[i - 1] * (1.0 - ema_alpha);
        }
     }
   else
     {
      for(int i = limit; i < rates_total; i++)
        {
         if(i <= ema_seed_bar) continue;
         double price_i = GetPrice(Applied_Price, i, open, high, low, close);
         EmaBuffer[i] = price_i * ema_alpha + EmaBuffer[i - 1] * (1.0 - ema_alpha);
        }
     }

//--- STEP 4: Assign visible buffers
   int draw_start = MathMax(ema_seed_bar, atr_seed_bar);
   int assign_start = (prev_calculated <= 0) ? draw_start : limit;
   for(int i = assign_start; i < rates_total; i++)
     {
      if(i < draw_start)
        {
         MidBuffer[i] = InnerUpperBuffer[i] = InnerLowerBuffer[i] =
         OuterUpperBuffer[i] = OuterLowerBuffer[i] = EMPTY_VALUE;
         continue;
        }
      double mid = EmaBuffer[i];
      double atr = AtrBuffer[i];
      MidBuffer[i]        = mid;
      InnerUpperBuffer[i] = mid + Multiplier_Inner * atr;
      InnerLowerBuffer[i] = mid - Multiplier_Inner * atr;
      OuterUpperBuffer[i] = mid + Multiplier_Outer * atr;
      OuterLowerBuffer[i] = mid - Multiplier_Outer * atr;
     }

//=================================================================
//  UPDATE UI ELEMENTS ON TICK (supplement to timer)
//=================================================================
   if(Enable_MTF_Box)   UpdateMtfBox();
   if(Enable_Countdown) UpdateCountdownLabel();

   return(rates_total);
  }

//+------------------------------------------------------------------+
//| Update / Create the MTF Background Rectangle                     |
//+------------------------------------------------------------------+
void UpdateMtfBox()
  {
//--- Determine the higher timeframe
   ENUM_TIMEFRAMES htf = PERIOD_CURRENT;
   if(_Period == PERIOD_M1)       htf = PERIOD_M5;
   else if(_Period == PERIOD_M5)  htf = PERIOD_M15;
   else
     {
      //--- Not M1 or M5: remove the box if it exists and return
      if(ObjectFind(0, g_RectName) >= 0)
         ObjectDelete(0, g_RectName);
      return;
     }

//--- Get the latest bar of the higher timeframe
   MqlRates htf_rates[];
   if(CopyRates(_Symbol, htf, 0, 1, htf_rates) <= 0)
      return; // Data not ready yet

   datetime box_time1 = htf_rates[0].time;                          // HTF bar open time
   datetime box_time2 = box_time1 + PeriodSeconds(htf);             // HTF bar close time (theoretical)
   double   box_high  = htf_rates[0].high;
   double   box_low   = htf_rates[0].low;

//--- Create the rectangle if it doesn't exist
   if(ObjectFind(0, g_RectName) < 0)
     {
      ObjectCreate(0, g_RectName, OBJ_RECTANGLE, 0,
                   box_time1, box_high, box_time2, box_low);
      //--- Set visual properties
      ObjectSetInteger(0, g_RectName, OBJPROP_COLOR,      Box_Color);
      ObjectSetInteger(0, g_RectName, OBJPROP_STYLE,      STYLE_SOLID);
      ObjectSetInteger(0, g_RectName, OBJPROP_WIDTH,      1);
      ObjectSetInteger(0, g_RectName, OBJPROP_BACK,       true);
      ObjectSetInteger(0, g_RectName, OBJPROP_FILL,       true);
      ObjectSetInteger(0, g_RectName, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, g_RectName, OBJPROP_HIDDEN,     true);
     }
   else
     {
      //--- Update existing rectangle's anchor points
      ObjectSetInteger(0, g_RectName, OBJPROP_TIME,  0, box_time1);
      ObjectSetDouble(0,  g_RectName, OBJPROP_PRICE, 0, box_high);
      ObjectSetInteger(0, g_RectName, OBJPROP_TIME,  1, box_time2);
      ObjectSetDouble(0,  g_RectName, OBJPROP_PRICE, 1, box_low);
     }

   ChartRedraw(0);
  }

//+------------------------------------------------------------------+
//| Update / Create the Candle Countdown Label                       |
//+------------------------------------------------------------------+
void UpdateCountdownLabel()
  {
//--- Only display on M1 or M5
   if(_Period != PERIOD_M1 && _Period != PERIOD_M5)
     {
      if(ObjectFind(0, g_LabelName) >= 0)
         ObjectDelete(0, g_LabelName);
      return;
     }

//--- Calculate remaining seconds until current candle closes
   int    period_sec = PeriodSeconds(_Period);
   long   now_sec    = (long)TimeCurrent();
   long   elapsed    = now_sec % (long)period_sec;
   long   remaining  = (long)period_sec - elapsed;
   //--- When elapsed == 0 (exactly at bar open), show full countdown
   if(elapsed == 0) remaining = (long)period_sec;

   int minutes = (int)(remaining / 60);
   int seconds = (int)(remaining % 60);
   string text = StringFormat("%02d:%02d", minutes, seconds);

//--- Create the label if it doesn't exist
   if(ObjectFind(0, g_LabelName) < 0)
     {
      ObjectCreate(0, g_LabelName, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, g_LabelName, OBJPROP_CORNER,    CORNER_RIGHT_LOWER);
      ObjectSetInteger(0, g_LabelName, OBJPROP_ANCHOR,    ANCHOR_RIGHT_LOWER);
      ObjectSetInteger(0, g_LabelName, OBJPROP_XDISTANCE, 20);
      ObjectSetInteger(0, g_LabelName, OBJPROP_YDISTANCE, 20);
      ObjectSetInteger(0, g_LabelName, OBJPROP_COLOR,     Countdown_Color);
      ObjectSetInteger(0, g_LabelName, OBJPROP_FONTSIZE,  Countdown_FontSize);
      ObjectSetString(0,  g_LabelName, OBJPROP_FONT,      "Arial Bold");
      ObjectSetInteger(0, g_LabelName, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, g_LabelName, OBJPROP_HIDDEN,    true);
     }

//--- Update the text
   ObjectSetString(0, g_LabelName, OBJPROP_TEXT, text);
   ChartRedraw(0);
  }

//+------------------------------------------------------------------+
//| Helper: Get the applied price for a specific bar index           |
//+------------------------------------------------------------------+
double GetPrice(ENUM_APPLIED_PRICE type, int index,
                const double &open[], const double &high[],
                const double &low[],  const double &close[])
  {
   switch(type)
     {
      case PRICE_CLOSE:    return close[index];
      case PRICE_OPEN:     return open[index];
      case PRICE_HIGH:     return high[index];
      case PRICE_LOW:      return low[index];
      case PRICE_MEDIAN:   return (high[index] + low[index]) / 2.0;
      case PRICE_TYPICAL:  return (high[index] + low[index] + close[index]) / 3.0;
      case PRICE_WEIGHTED: return (high[index] + low[index] + 2.0 * close[index]) / 4.0;
     }
   return close[index]; // Default fallback
  }
//+------------------------------------------------------------------+
