//+------------------------------------------------------------------+
//|                                 Double_Keltner_Channel_TV.mq5    |
//|                        Copyright 2026, Manus, www.manus.im       |
//|                                  GitHub: Ruihao-cn/trade          |
//+------------------------------------------------------------------+
//| Description:                                                      |
//|   Double Keltner Channel indicator aligned 100% with TradingView. |
//|   - Middle line: Self-implemented EMA (seed = SMA).               |
//|   - ATR: Self-implemented RMA/Wilder's MA on True Range           |
//|          (seed = SMA of first N TRs). NOT using iATR.             |
//|   - Inner bands: EMA +/- Multiplier_Inner * TV_ATR                |
//|   - Outer bands: EMA +/- Multiplier_Outer * TV_ATR                |
//+------------------------------------------------------------------+
#property copyright "Copyright 2026, Manus, www.manus.im"
#property link      "https://www.manus.im"
#property version   "3.10"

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

//---- Input Parameters -----------------------------------------------
input int                  MA_Period        = 50;           // MA Period (Middle Line)
input ENUM_MA_METHOD       MA_Method        = MODE_EMA;    // MA Method (EMA for TV alignment)
input ENUM_APPLIED_PRICE   Applied_Price    = PRICE_CLOSE; // Applied Price
input int                  ATR_Period       = 10;           // ATR Period (RMA)
input double               Multiplier_Inner = 2.75;        // Inner Channel Multiplier
input double               Multiplier_Outer = 3.75;        // Outer Channel Multiplier

//---- Indicator Buffers (Visible: index 0-4) -------------------------
double MidBuffer[];
double InnerUpperBuffer[];
double InnerLowerBuffer[];
double OuterUpperBuffer[];
double OuterLowerBuffer[];

//---- Internal Buffers (Calculation: index 5-7) ----------------------
double TrBuffer[];   // True Range
double AtrBuffer[];  // RMA of TR (TV-style ATR)
double EmaBuffer[];  // Self-implemented EMA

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

//--- Set indicator short name
   IndicatorSetString(INDICATOR_SHORTNAME,
      "DoubleKeltner_TV(" + IntegerToString(MA_Period) + ","
      + IntegerToString(ATR_Period) + ","
      + DoubleToString(Multiplier_Inner, 2) + ","
      + DoubleToString(Multiplier_Outer, 2) + ")");

//--- Set digits
   IndicatorSetInteger(INDICATOR_DIGITS, _Digits);

   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| Custom indicator iteration function                              |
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
//--- Minimum bars required: we need at least max(MA_Period, ATR_Period)+1 bars
//    because TR starts from bar index 1 (needs prevClose).
   int min_bars = MathMax(MA_Period, ATR_Period) + 1;
   if(rates_total < min_bars)
      return(0);

//--- Determine the starting bar for calculation
   int limit;
   if(prev_calculated <= 0)
     {
      //--- Full recalculation: initialize all internal buffers
      ArrayInitialize(TrBuffer,  0.0);
      ArrayInitialize(AtrBuffer, 0.0);
      ArrayInitialize(EmaBuffer, 0.0);
      limit = 1; // TR needs prevClose, so start from bar 1
     }
   else
     {
      //--- Incremental update: recalculate from the last completed bar
      limit = prev_calculated - 1;
     }

//--- Pre-calculate constants
   double ema_alpha = 2.0 / (MA_Period + 1.0);

//--- ============================================================
//--- STEP 1: Calculate True Range for all bars in range
//--- ============================================================
   for(int i = limit; i < rates_total; i++)
     {
      double hl  = high[i] - low[i];
      double hpc = MathAbs(high[i] - close[i - 1]);
      double lpc = MathAbs(low[i]  - close[i - 1]);
      TrBuffer[i] = MathMax(hl, MathMax(hpc, lpc));
     }

//--- ============================================================
//--- STEP 2: Calculate RMA-based ATR (TradingView ta.atr logic)
//--- Seed: SMA of first ATR_Period TRs (bars 1..ATR_Period)
//--- Then: RMA[i] = (RMA[i-1] * (Period-1) + TR[i]) / Period
//--- ============================================================
   //--- Determine ATR seed bar index
   int atr_seed_bar = ATR_Period; // bars 1..ATR_Period => seed at bar ATR_Period

   if(prev_calculated <= 0)
     {
      //--- Calculate seed: SMA of TR[1] .. TR[ATR_Period]
      double sum_tr = 0.0;
      for(int j = 1; j <= ATR_Period; j++)
         sum_tr += TrBuffer[j];
      AtrBuffer[atr_seed_bar] = sum_tr / ATR_Period;

      //--- Continue RMA from atr_seed_bar+1
      for(int i = atr_seed_bar + 1; i < rates_total; i++)
         AtrBuffer[i] = (AtrBuffer[i - 1] * (ATR_Period - 1) + TrBuffer[i]) / ATR_Period;
     }
   else
     {
      //--- Incremental: just continue from limit
      for(int i = limit; i < rates_total; i++)
        {
         if(i <= atr_seed_bar)
            continue; // seed already computed on full recalc
         AtrBuffer[i] = (AtrBuffer[i - 1] * (ATR_Period - 1) + TrBuffer[i]) / ATR_Period;
        }
     }

//--- ============================================================
//--- STEP 3: Calculate EMA of Applied Price (TradingView ta.ema)
//--- Seed: SMA of first MA_Period prices (bars 0..MA_Period-1)
//--- Then: EMA[i] = Price[i]*alpha + EMA[i-1]*(1-alpha)
//--- ============================================================
   int ema_seed_bar = MA_Period - 1; // bars 0..MA_Period-1 => seed at bar MA_Period-1

   if(prev_calculated <= 0)
     {
      //--- Calculate seed: SMA of Price[0] .. Price[MA_Period-1]
      double sum_price = 0.0;
      for(int j = 0; j < MA_Period; j++)
         sum_price += GetPrice(Applied_Price, j, open, high, low, close);
      EmaBuffer[ema_seed_bar] = sum_price / MA_Period;

      //--- Continue EMA from ema_seed_bar+1
      for(int i = ema_seed_bar + 1; i < rates_total; i++)
        {
         double price_i = GetPrice(Applied_Price, i, open, high, low, close);
         EmaBuffer[i] = price_i * ema_alpha + EmaBuffer[i - 1] * (1.0 - ema_alpha);
        }
     }
   else
     {
      //--- Incremental: just continue from limit
      for(int i = limit; i < rates_total; i++)
        {
         if(i <= ema_seed_bar)
            continue; // seed already computed on full recalc
         double price_i = GetPrice(Applied_Price, i, open, high, low, close);
         EmaBuffer[i] = price_i * ema_alpha + EmaBuffer[i - 1] * (1.0 - ema_alpha);
        }
     }

//--- ============================================================
//--- STEP 4: Assign visible buffers
//--- ============================================================
   int draw_start = MathMax(ema_seed_bar, atr_seed_bar);
   int assign_start = (prev_calculated <= 0) ? draw_start : limit;

   for(int i = assign_start; i < rates_total; i++)
     {
      if(i < draw_start)
        {
         MidBuffer[i]        = EMPTY_VALUE;
         InnerUpperBuffer[i] = EMPTY_VALUE;
         InnerLowerBuffer[i] = EMPTY_VALUE;
         OuterUpperBuffer[i] = EMPTY_VALUE;
         OuterLowerBuffer[i] = EMPTY_VALUE;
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

//--- Return value of prev_calculated for next call
   return(rates_total);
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
