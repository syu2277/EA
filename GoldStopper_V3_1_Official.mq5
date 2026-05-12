//+------------------------------------------------------------------+
//|                                      GoldStopper_V3_1_Official.mq5  |
//|                 Gold Stopper V3.1 - Parent/Child Position Manager  |
//+------------------------------------------------------------------+
#property copyright "GoldStopper"
#property version   "3.10"
#property strict

#include <Trade/Trade.mqh>

CTrade trade;

//+------------------------------------------------------------------+
//| 入力パラメータ                                                     |
//+------------------------------------------------------------------+

//-------------------------
// 基本設定
//-------------------------
input string Inp管理対象シンボル = "XAUUSDp";       // 管理対象シンボル。業者名に合わせる
input bool   Inpこのシンボルだけ管理 = true;
input bool   Inp裁量ポジションを管理 = true;        // MagicNumber 0 を親ポジとして管理
input bool   InpEA追加ポジションも管理 = true;      // このEAが出した追加ポジションを子ポジとして管理
input long   InpEAマジック番号 = 506011;
input double InpGoldの1pip価格 = 0.01;              // 1pip = 0.01ドル
input int    Inp許容スリッページPoints = 50;
input int    Inp最大管理ポジション数 = 10;          // 警告・追加制御用。管理自体は安全優先で継続

//-------------------------
// 初期SL・追加指値
//-------------------------
input bool   InpSL未設定なら自動設定 = true;
input int    Inp初期SL_pips = 1000;                 // 基本1000pips = 10ドル
input bool   Inp追加指値を使う = true;
input double Inp追加ロット倍率 = 1.0;
input int    Inp親ポジションごとの最大追加回数 = 1;
input bool   InpEA追加ポジションには追加しない = true;
input int    Inp最大追加指値数 = 3;                 // 追加指値だけ最大3本まで
input bool   Inp建値SL後に追加指値を削除 = true;
input bool   Inp親決済後に追加指値を削除 = true;

//-------------------------
// 親ポジ基準 建値SL
//-------------------------
input bool   Inp建値SLを使う = true;
input int    Inp建値判定_pips = 700;                // 親ポジ基準 +700pips固定
input int    Inp建値SLオフセット_pips = 100;        // 親建値±100pipsへ親子両方を移動

//-------------------------
// 親ポジ基準 +1500処理
//-------------------------
input bool   Inp固定利確を使う = true;
input int    Inp固定利確開始_pips = 1500;
input double Inp子なし親部分利確率_percent = 50.0;  // 子なし：親50%決済
input bool   Inp子ありなら親のみ全利確 = true;      // 子あり：親だけ全利確、子を残す

//-------------------------
// Buy 20SMAトレール・20SMA割れ決済
//-------------------------
input bool   InpBuy20SMAトレールを使う = true;
input ENUM_TIMEFRAMES InpBuy20SMAトレール時間足 = PERIOD_M15;
input int    InpBuy20SMAトレールバッファ_pips = 200;
input bool   InpBuy最低保証SLを使う = true;              // V3.1：+1500後、残ポジ建値+1000pipsを最低保証
input int    InpBuy最低保証SL_pips = 1000;              // 親残り/子残り、それぞれ「残ったポジション自身の建値」基準
input bool   InpBuy20SMA割れ決済を使う = true;
input bool   InpBuy20SMA割れ決済は確定足 = true;

//-------------------------
// Sell pips階段トレール
//-------------------------
input bool   InpSell階段トレールを使う = true;
input int    InpSell階段開始_pips = 1500;
input int    InpSell階段間隔_pips = 500;
input int    InpSell階段戻し幅_pips = 500;           // 最大到達利益 - 500pips にSL

//-------------------------
// 200SMA 分利壁
//-------------------------
input bool   Inp200SMA分利を使う = true;
input bool   InpM15_200SMAを見る = true;
input bool   InpH1_200SMAを見る = true;
input bool   InpH4_200SMAを見る = true;
input int    Inp200SMAタッチバッファ_pips = 100;
input int    Inp200SMA密集同一壁_pips = 300;         // 300pips以内なら同じ壁扱い
input double Inp200SMA分利率_percent = 50.0;
input bool   Inp最後の200SMAで全利確 = true;

//-------------------------
// ラグ改善・通知・表示
//-------------------------
input bool   Inp1秒タイマー監視を使う = true;
input bool   Inpスマホ通知を使う = false;
input bool   Inpチャート表示を使う = true;
input bool   Inp詳細ログを出す = true;

//+------------------------------------------------------------------+
//| 内部                                                               |
//+------------------------------------------------------------------+

string PREFIX = "GSV3_";
string ADD_PREFIX = "GS_ADD_";
string g_lastAction = "なし";
datetime g_lastActionTime = 0;
bool g_processing = false;

//+------------------------------------------------------------------+
string OnOff(bool v){ return v ? "ON" : "OFF"; }

//+------------------------------------------------------------------+
string TfName(ENUM_TIMEFRAMES tf)
{
   if(tf == PERIOD_M1)  return "M1";
   if(tf == PERIOD_M5)  return "M5";
   if(tf == PERIOD_M15) return "M15";
   if(tf == PERIOD_M30) return "M30";
   if(tf == PERIOD_H1)  return "H1";
   if(tf == PERIOD_H4)  return "H4";
   if(tf == PERIOD_D1)  return "D1";
   return IntegerToString((int)tf);
}

//+------------------------------------------------------------------+
double PipsToPrice(double pips){ return pips * InpGoldの1pip価格; }

//+------------------------------------------------------------------+
double PriceToPips(double price_diff)
{
   if(InpGoldの1pip価格 <= 0.0) return 0.0;
   return price_diff / InpGoldの1pip価格;
}

//+------------------------------------------------------------------+
string TargetSymbol()
{
   if(StringLen(Inp管理対象シンボル) > 0) return Inp管理対象シンボル;
   return _Symbol;
}

//+------------------------------------------------------------------+
bool IsTargetSymbol(string symbol)
{
   if(!Inpこのシンボルだけ管理) return true;
   return symbol == TargetSymbol();
}

//+------------------------------------------------------------------+
double NormalizePrice(string symbol, double price)
{
   int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   return NormalizeDouble(price, digits);
}

//+------------------------------------------------------------------+
double NormalizeVolume(string symbol, double volume)
{
   double minLot  = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX);
   double stepLot = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);

   if(volume < minLot) volume = minLot;
   if(volume > maxLot) volume = maxLot;
   if(stepLot > 0.0) volume = MathFloor(volume / stepLot) * stepLot;

   int digits = 2;
   if(stepLot == 0.001) digits = 3;
   else if(stepLot == 0.01) digits = 2;
   else if(stepLot == 0.1) digits = 1;

   return NormalizeDouble(volume, digits);
}

//+------------------------------------------------------------------+
void SetLastAction(string msg)
{
   g_lastAction = msg;
   g_lastActionTime = TimeCurrent();
}

//+------------------------------------------------------------------+
void LogMsg(string msg)
{
   SetLastAction(msg);
   if(Inp詳細ログを出す) Print("[GoldストッパーV3] ", msg);
}

//+------------------------------------------------------------------+
void NotifyMsg(string msg)
{
   LogMsg(msg);
   if(Inpスマホ通知を使う) SendNotification("[GoldストッパーV3] " + msg);
}

//+------------------------------------------------------------------+
string GVName(string key, ulong ticket)
{
   return PREFIX + key + "_" + IntegerToString((long)ticket);
}

//+------------------------------------------------------------------+
bool GetFlag(string key, ulong ticket){ return GlobalVariableCheck(GVName(key, ticket)); }
void SetFlag(string key, ulong ticket){ GlobalVariableSet(GVName(key, ticket), (double)TimeCurrent()); }

//+------------------------------------------------------------------+
double GetGV(string key, ulong ticket, double def=0.0)
{
   string name = GVName(key, ticket);
   if(!GlobalVariableCheck(name)) return def;
   return GlobalVariableGet(name);
}

//+------------------------------------------------------------------+
void SetGV(string key, ulong ticket, double value)
{
   GlobalVariableSet(GVName(key, ticket), value);
}

//+------------------------------------------------------------------+
double GetMA(string symbol, ENUM_TIMEFRAMES tf, int period, int shift)
{
   int handle = iMA(symbol, tf, period, 0, MODE_SMA, PRICE_CLOSE);
   if(handle == INVALID_HANDLE) return 0.0;

   double buffer[];
   ArraySetAsSeries(buffer, true);
   int copied = CopyBuffer(handle, 0, shift, 1, buffer);
   IndicatorRelease(handle);
   if(copied <= 0) return 0.0;
   return buffer[0];
}

//+------------------------------------------------------------------+
double GetClose(string symbol, ENUM_TIMEFRAMES tf, int shift)
{
   double closeArr[];
   ArraySetAsSeries(closeArr, true);
   int copied = CopyClose(symbol, tf, shift, 1, closeArr);
   if(copied <= 0) return 0.0;
   return closeArr[0];
}

//+------------------------------------------------------------------+
datetime GetBarTime(string symbol, ENUM_TIMEFRAMES tf, int shift)
{
   datetime times[];
   ArraySetAsSeries(times, true);
   int copied = CopyTime(symbol, tf, shift, 1, times);
   if(copied <= 0) return 0;
   return times[0];
}

//+------------------------------------------------------------------+
bool IsBuyPosition(){ return PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY; }
bool IsSellPosition(){ return PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_SELL; }

//+------------------------------------------------------------------+
bool CommentHasAddPrefix(string comment)
{
   return StringFind(comment, ADD_PREFIX) >= 0;
}

//+------------------------------------------------------------------+
ulong ParentTicketFromComment(string comment)
{
   int pos = StringFind(comment, ADD_PREFIX);
   if(pos < 0) return 0;

   string s = StringSubstr(comment, pos + StringLen(ADD_PREFIX));
   int cut = StringFind(s, " ");
   if(cut >= 0) s = StringSubstr(s, 0, cut);
   cut = StringFind(s, "_");
   if(cut >= 0) s = StringSubstr(s, 0, cut);

   long v = StringToInteger(s);
   if(v <= 0) return 0;
   return (ulong)v;
}

//+------------------------------------------------------------------+
bool IsChildPosition()
{
   if(PositionGetInteger(POSITION_MAGIC) != InpEAマジック番号) return false;
   string comment = PositionGetString(POSITION_COMMENT);
   return CommentHasAddPrefix(comment);
}

//+------------------------------------------------------------------+
bool IsManagedPosition()
{
   string symbol = PositionGetString(POSITION_SYMBOL);
   if(!IsTargetSymbol(symbol)) return false;

   long magic = PositionGetInteger(POSITION_MAGIC);
   if(Inp裁量ポジションを管理 && magic == 0) return true;
   if(InpEA追加ポジションも管理 && magic == InpEAマジック番号) return true;
   return false;
}

//+------------------------------------------------------------------+
bool IsParentPosition()
{
   if(!IsManagedPosition()) return false;
   if(IsChildPosition()) return false;

   long magic = PositionGetInteger(POSITION_MAGIC);
   if(Inp裁量ポジションを管理 && magic == 0) return true;

   // 将来の拡張用：現状はGoldストッパーの子ポジ以外のEAマジックは親扱いしない
   return false;
}

//+------------------------------------------------------------------+
double CurrentProfitPipsByOpen(string symbol, bool isBuy, double openPrice)
{
   double bid = SymbolInfoDouble(symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);
   if(isBuy) return PriceToPips(bid - openPrice);
   return PriceToPips(openPrice - ask);
}

//+------------------------------------------------------------------+
bool ImproveSL(bool isBuy, double newSL, double oldSL)
{
   if(oldSL <= 0.0) return true;
   if(isBuy) return newSL > oldSL;
   return newSL < oldSL;
}

//+------------------------------------------------------------------+
bool ValidSLDistance(string symbol, bool isBuy, double sl)
{
   double bid = SymbolInfoDouble(symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);

   int stopsLevel = (int)SymbolInfoInteger(symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   double minDistance = stopsLevel * point;

   if(isBuy) return (bid - sl) > minDistance;
   return (sl - ask) > minDistance;
}

//+------------------------------------------------------------------+
bool ModifyPositionSLTP(ulong ticket, string symbol, double sl, double tp, string reason)
{
   sl = NormalizePrice(symbol, sl);
   if(tp > 0.0) tp = NormalizePrice(symbol, tp);

   if(!trade.PositionModify(ticket, sl, tp))
   {
      LogMsg(reason + " 失敗 ticket=" + IntegerToString((long)ticket) +
             " retcode=" + IntegerToString((int)trade.ResultRetcode()) +
             " " + trade.ResultRetcodeDescription());
      return false;
   }

   NotifyMsg(reason + " 完了 ticket=" + IntegerToString((long)ticket) +
             " SL=" + DoubleToString(sl, (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS)));
   return true;
}

//+------------------------------------------------------------------+
bool ClosePositionFull(ulong ticket, string reason)
{
   if(!PositionSelectByTicket(ticket)) return false;
   string symbol = PositionGetString(POSITION_SYMBOL);

   if(!trade.PositionClose(ticket, Inp許容スリッページPoints))
   {
      LogMsg(reason + " 全決済失敗 ticket=" + IntegerToString((long)ticket) +
             " retcode=" + IntegerToString((int)trade.ResultRetcode()) +
             " " + trade.ResultRetcodeDescription());
      return false;
   }

   NotifyMsg(reason + " 全決済 ticket=" + IntegerToString((long)ticket) + " " + symbol);
   return true;
}

//+------------------------------------------------------------------+
bool ClosePositionPartial(ulong ticket, double percent, string reason)
{
   if(!PositionSelectByTicket(ticket)) return false;

   string symbol = PositionGetString(POSITION_SYMBOL);
   double volume = PositionGetDouble(POSITION_VOLUME);
   double closeVolume = NormalizeVolume(symbol, volume * percent / 100.0);
   double minLot = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);

   if(closeVolume < minLot)
   {
      LogMsg(reason + " 部分決済スキップ：ロットが小さすぎます ticket=" + IntegerToString((long)ticket));
      return false;
   }

   if((volume - closeVolume) < minLot)
      return ClosePositionFull(ticket, reason + " 残量が最小ロット未満");

   if(!trade.PositionClosePartial(ticket, closeVolume, Inp許容スリッページPoints))
   {
      LogMsg(reason + " 部分決済失敗 ticket=" + IntegerToString((long)ticket) +
             " volume=" + DoubleToString(closeVolume, 2) +
             " retcode=" + IntegerToString((int)trade.ResultRetcode()) +
             " " + trade.ResultRetcodeDescription());
      return false;
   }

   NotifyMsg(reason + " 部分決済 ticket=" + IntegerToString((long)ticket) +
             " volume=" + DoubleToString(closeVolume, 2));
   return true;
}

//+------------------------------------------------------------------+
int CountManagedPositions()
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(!PositionSelectByTicket(ticket)) continue;
      if(IsManagedPosition()) count++;
   }
   return count;
}

//+------------------------------------------------------------------+
int CountAddPendingOrders()
{
   int count = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong orderTicket = OrderGetTicket(i);
      if(orderTicket == 0) continue;
      if(!OrderSelect(orderTicket)) continue;
      if(!IsTargetSymbol(OrderGetString(ORDER_SYMBOL))) continue;
      if(OrderGetInteger(ORDER_MAGIC) != InpEAマジック番号) continue;
      if(CommentHasAddPrefix(OrderGetString(ORDER_COMMENT))) count++;
   }
   return count;
}

//+------------------------------------------------------------------+
bool DeletePendingAddOrdersForParent(ulong parentTicket, string reason)
{
   bool deleted = false;
   string key = ADD_PREFIX + IntegerToString((long)parentTicket);

   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong orderTicket = OrderGetTicket(i);
      if(orderTicket == 0) continue;
      if(!OrderSelect(orderTicket)) continue;
      if(!IsTargetSymbol(OrderGetString(ORDER_SYMBOL))) continue;
      if(OrderGetInteger(ORDER_MAGIC) != InpEAマジック番号) continue;

      string comment = OrderGetString(ORDER_COMMENT);
      if(StringFind(comment, key) < 0) continue;

      if(trade.OrderDelete(orderTicket))
      {
         deleted = true;
         NotifyMsg(reason + "：追加指値削除 order=" + IntegerToString((long)orderTicket));
      }
      else
      {
         LogMsg(reason + "：追加指値削除失敗 order=" + IntegerToString((long)orderTicket) +
                " retcode=" + IntegerToString((int)trade.ResultRetcode()) +
                " " + trade.ResultRetcodeDescription());
      }
   }
   return deleted;
}

//+------------------------------------------------------------------+
bool HasPendingAddOrderForParent(ulong parentTicket)
{
   string key = ADD_PREFIX + IntegerToString((long)parentTicket);
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong orderTicket = OrderGetTicket(i);
      if(orderTicket == 0) continue;
      if(!OrderSelect(orderTicket)) continue;
      if(!IsTargetSymbol(OrderGetString(ORDER_SYMBOL))) continue;
      if(OrderGetInteger(ORDER_MAGIC) != InpEAマジック番号) continue;
      if(StringFind(OrderGetString(ORDER_COMMENT), key) >= 0) return true;
   }
   return false;
}

//+------------------------------------------------------------------+
ulong FindChildPositionForParent(ulong parentTicket)
{
   string key = ADD_PREFIX + IntegerToString((long)parentTicket);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(!PositionSelectByTicket(ticket)) continue;
      if(!IsTargetSymbol(PositionGetString(POSITION_SYMBOL))) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpEAマジック番号) continue;

      string comment = PositionGetString(POSITION_COMMENT);
      if(StringFind(comment, key) >= 0)
      {
         SetFlag("CHILD_FILLED", parentTicket);
         SetGV("CHILD_TICKET", parentTicket, (double)ticket);
         return ticket;
      }
   }
   return 0;
}

//+------------------------------------------------------------------+
void StoreParentInfo(ulong parentTicket)
{
   if(!PositionSelectByTicket(parentTicket)) return;

   string symbol = PositionGetString(POSITION_SYMBOL);
   bool isBuy = IsBuyPosition();
   double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
   double sl = PositionGetDouble(POSITION_SL);
   datetime posTime = (datetime)PositionGetInteger(POSITION_TIME);

   SetGV("PARENT_OPEN", parentTicket, openPrice);
   SetGV("PARENT_SIDE", parentTicket, isBuy ? 1.0 : -1.0);
   SetGV("PARENT_TIME", parentTicket, (double)posTime);
   if(sl > 0.0) SetGV("PARENT_INITIAL_SL", parentTicket, sl);
   SetGV("SYMBOL_DIGITS", parentTicket, (double)SymbolInfoInteger(symbol, SYMBOL_DIGITS));
}

//+------------------------------------------------------------------+
bool GetParentBasis(ulong parentTicket, double &openPrice, bool &isBuy)
{
   openPrice = GetGV("PARENT_OPEN", parentTicket, 0.0);
   double side = GetGV("PARENT_SIDE", parentTicket, 0.0);

   if(openPrice <= 0.0 || side == 0.0)
   {
      if(PositionSelectByTicket(parentTicket))
      {
         openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
         isBuy = IsBuyPosition();
         StoreParentInfo(parentTicket);
         return true;
      }
      return false;
   }

   isBuy = side > 0.0;
   return true;
}

//+------------------------------------------------------------------+
void EnsureInitialSLForParent(ulong parentTicket)
{
   if(!InpSL未設定なら自動設定) return;
   if(!PositionSelectByTicket(parentTicket)) return;
   if(!IsParentPosition()) return;

   string symbol = PositionGetString(POSITION_SYMBOL);
   bool isBuy = IsBuyPosition();
   bool isSell = IsSellPosition();
   if(!isBuy && !isSell) return;

   double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
   double sl = PositionGetDouble(POSITION_SL);
   double tp = PositionGetDouble(POSITION_TP);
   if(sl > 0.0)
   {
      StoreParentInfo(parentTicket);
      return;
   }

   double newSL = isBuy ? openPrice - PipsToPrice(Inp初期SL_pips)
                        : openPrice + PipsToPrice(Inp初期SL_pips);

   if(!ValidSLDistance(symbol, isBuy, newSL))
   {
      LogMsg("初期SL設定スキップ：現在値に近すぎます ticket=" + IntegerToString((long)parentTicket));
      return;
   }

   if(ModifyPositionSLTP(parentTicket, symbol, newSL, tp, "親 初期SL設定"))
      StoreParentInfo(parentTicket);
}

//+------------------------------------------------------------------+
bool ParentAddAlreadyUsed(ulong parentTicket)
{
   if(GetFlag("ADD_PLACED", parentTicket)) return true;
   if(GetFlag("CHILD_FILLED", parentTicket)) return true;
   return false;
}

//+------------------------------------------------------------------+
void PlaceAddLimitIfNeeded(ulong parentTicket)
{
   if(!Inp追加指値を使う) return;
   if(Inp親ポジションごとの最大追加回数 <= 0) return;
   if(!PositionSelectByTicket(parentTicket)) return;
   if(!IsParentPosition()) return;

   if(InpEA追加ポジションには追加しない && IsChildPosition()) return;
   if(ParentAddAlreadyUsed(parentTicket)) return;

   if(HasPendingAddOrderForParent(parentTicket))
   {
      SetFlag("ADD_PLACED", parentTicket);
      return;
   }

   if(FindChildPositionForParent(parentTicket) > 0)
   {
      SetFlag("CHILD_FILLED", parentTicket);
      return;
   }

   if(CountAddPendingOrders() >= Inp最大追加指値数)
   {
      LogMsg("追加指値スキップ：追加指値数が上限です count=" + IntegerToString(CountAddPendingOrders()));
      return;
   }

   if(CountManagedPositions() >= Inp最大管理ポジション数)
   {
      LogMsg("追加指値スキップ：管理ポジション数が上限以上です count=" + IntegerToString(CountManagedPositions()));
      return;
   }

   string symbol = PositionGetString(POSITION_SYMBOL);
   bool isBuy = IsBuyPosition();
   bool isSell = IsSellPosition();
   if(!isBuy && !isSell) return;

   double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
   double sl = PositionGetDouble(POSITION_SL);
   double tp = PositionGetDouble(POSITION_TP);
   double volume = PositionGetDouble(POSITION_VOLUME);
   if(sl <= 0.0) return;

   double addPrice = NormalizePrice(symbol, (openPrice + sl) / 2.0);
   double addVolume = NormalizeVolume(symbol, volume * Inp追加ロット倍率);
   if(addVolume <= 0.0) return;

   double bid = SymbolInfoDouble(symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);
   string orderComment = ADD_PREFIX + IntegerToString((long)parentTicket);

   trade.SetExpertMagicNumber(InpEAマジック番号);
   trade.SetDeviationInPoints(Inp許容スリッページPoints);

   bool result = false;
   if(isBuy)
   {
      if(addPrice >= ask)
      {
         LogMsg("追加BuyLimitスキップ：追加価格が現在Ask以上 parent=" + IntegerToString((long)parentTicket));
         return;
      }
      result = trade.BuyLimit(addVolume, addPrice, symbol, sl, tp, ORDER_TIME_GTC, 0, orderComment);
   }
   else
   {
      if(addPrice <= bid)
      {
         LogMsg("追加SellLimitスキップ：追加価格が現在Bid以下 parent=" + IntegerToString((long)parentTicket));
         return;
      }
      result = trade.SellLimit(addVolume, addPrice, symbol, sl, tp, ORDER_TIME_GTC, 0, orderComment);
   }

   if(result)
   {
      SetFlag("ADD_PLACED", parentTicket);
      StoreParentInfo(parentTicket);
      NotifyMsg("親ごと追加指値設置 parent=" + IntegerToString((long)parentTicket) +
                " price=" + DoubleToString(addPrice, (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS)) +
                " lot=" + DoubleToString(addVolume, 2));
   }
   else
   {
      LogMsg("追加指値失敗 parent=" + IntegerToString((long)parentTicket) +
             " retcode=" + IntegerToString((int)trade.ResultRetcode()) +
             " " + trade.ResultRetcodeDescription());
   }
}

//+------------------------------------------------------------------+
bool MoveOneSLToParentBE(ulong ticket, ulong parentTicket, double parentOpen, bool parentIsBuy, string reason)
{
   if(!PositionSelectByTicket(ticket)) return false;
   string symbol = PositionGetString(POSITION_SYMBOL);
   bool posIsBuy = IsBuyPosition();
   bool posIsSell = IsSellPosition();
   if(!posIsBuy && !posIsSell) return false;

   // 親子は同方向前提。万一違う場合は触らない。
   if(posIsBuy != parentIsBuy) return false;

   double tp = PositionGetDouble(POSITION_TP);
   double oldSL = PositionGetDouble(POSITION_SL);
   double newSL = parentIsBuy ? parentOpen + PipsToPrice(Inp建値SLオフセット_pips)
                              : parentOpen - PipsToPrice(Inp建値SLオフセット_pips);

   if(!ImproveSL(parentIsBuy, newSL, oldSL)) return false;
   if(!ValidSLDistance(symbol, parentIsBuy, newSL))
   {
      LogMsg(reason + " スキップ：現在値に近すぎます ticket=" + IntegerToString((long)ticket));
      return false;
   }

   return ModifyPositionSLTP(ticket, symbol, newSL, tp, reason);
}

//+------------------------------------------------------------------+
void ManageParentBreakeven(ulong parentTicket)
{
   if(!Inp建値SLを使う) return;
   if(GetFlag("BE", parentTicket)) return;
   if(!PositionSelectByTicket(parentTicket)) return;
   if(!IsParentPosition()) return;

   StoreParentInfo(parentTicket);

   string symbol = PositionGetString(POSITION_SYMBOL);
   bool isBuy = IsBuyPosition();
   double parentOpen = PositionGetDouble(POSITION_PRICE_OPEN);
   double profitPips = CurrentProfitPipsByOpen(symbol, isBuy, parentOpen);
   if(profitPips < Inp建値判定_pips) return;

   bool parentOK = MoveOneSLToParentBE(parentTicket, parentTicket, parentOpen, isBuy, "親基準 建値SL移動");
   ulong childTicket = FindChildPositionForParent(parentTicket);
   if(childTicket > 0)
      MoveOneSLToParentBE(childTicket, parentTicket, parentOpen, isBuy, "子も親基準 建値SL移動");

   if(parentOK)
   {
      SetFlag("BE", parentTicket);
      double beSL = isBuy ? parentOpen + PipsToPrice(Inp建値SLオフセット_pips)
                          : parentOpen - PipsToPrice(Inp建値SLオフセット_pips);
      SetGV("PARENT_BE_SL", parentTicket, beSL);
      if(Inp建値SL後に追加指値を削除)
         DeletePendingAddOrdersForParent(parentTicket, "親建値SL後");
   }
}

//+------------------------------------------------------------------+
void StartTrailingForParent(ulong parentTicket)
{
   SetFlag("TRAIL", parentTicket);
   SetGV("TRAIL_START_TIME", parentTicket, (double)TimeCurrent());
}

//+------------------------------------------------------------------+
void ManageParentFixedTakeProfit(ulong parentTicket)
{
   if(!Inp固定利確を使う) return;
   if(GetFlag("FIXED_DONE", parentTicket)) return;
   if(!PositionSelectByTicket(parentTicket)) return;
   if(!IsParentPosition()) return;

   StoreParentInfo(parentTicket);

   string symbol = PositionGetString(POSITION_SYMBOL);
   bool isBuy = IsBuyPosition();
   double parentOpen = PositionGetDouble(POSITION_PRICE_OPEN);
   double profitPips = CurrentProfitPipsByOpen(symbol, isBuy, parentOpen);
   if(profitPips < Inp固定利確開始_pips) return;

   // +1500到達時も親子SLを親基準+100へ再確認
   MoveOneSLToParentBE(parentTicket, parentTicket, parentOpen, isBuy, "+1500到達 親SL再確認");
   ulong childTicket = FindChildPositionForParent(parentTicket);
   if(childTicket > 0)
      MoveOneSLToParentBE(childTicket, parentTicket, parentOpen, isBuy, "+1500到達 子SL再確認");

   if(childTicket > 0 && Inp子ありなら親のみ全利確)
   {
      if(Inp親決済後に追加指値を削除)
         DeletePendingAddOrdersForParent(parentTicket, "親+1500全利確前");

      if(ClosePositionFull(parentTicket, "子あり 親基準+" + IntegerToString(Inp固定利確開始_pips) + " 親のみ利確"))
      {
         SetFlag("FIXED_DONE", parentTicket);
         SetFlag("PARENT_CLOSED", parentTicket);
         StartTrailingForParent(parentTicket);
      }
      return;
   }

   // 子なし：親を50%決済、残り親をトレール
   if(ClosePositionPartial(parentTicket, Inp子なし親部分利確率_percent,
                           "子なし 親基準+" + IntegerToString(Inp固定利確開始_pips)))
   {
      SetFlag("FIXED_DONE", parentTicket);
      StartTrailingForParent(parentTicket);
      if(Inp建値SL後に追加指値を削除)
         DeletePendingAddOrdersForParent(parentTicket, "親+1500部分利確後");
   }
}

//+------------------------------------------------------------------+
bool SMA20BuyExitSignal(string symbol, ENUM_TIMEFRAMES tf, datetime afterTime)
{
   double ma1 = GetMA(symbol, tf, 20, 1);
   double ma2 = GetMA(symbol, tf, 20, 2);
   double close1 = GetClose(symbol, tf, 1);
   double close2 = GetClose(symbol, tf, 2);
   datetime barTime1 = GetBarTime(symbol, tf, 1);
   if(ma1 <= 0.0 || ma2 <= 0.0 || close1 <= 0.0 || close2 <= 0.0 || barTime1 <= 0) return false;
   if(barTime1 <= afterTime) return false;

   if(InpBuy20SMA割れ決済は確定足)
      return (close2 >= ma2 && close1 < ma1);

   return close1 < ma1;
}

//+------------------------------------------------------------------+
void ManageBuySMA20Trailing(ulong ticket, ulong parentTicket)
{
   if(!InpBuy20SMAトレールを使う && !InpBuy最低保証SLを使う && !InpBuy20SMA割れ決済を使う) return;
   if(!PositionSelectByTicket(ticket)) return;
   if(!IsBuyPosition()) return;

   string symbol = PositionGetString(POSITION_SYMBOL);
   double sl = PositionGetDouble(POSITION_SL);
   double tp = PositionGetDouble(POSITION_TP);
   double ownOpen = PositionGetDouble(POSITION_PRICE_OPEN);

   // V3.1：+1500後のBuy残ポジは「残ったポジション自身の建値+1000pips」を最低保証にする。
   // 親だけ残った場合は親建値+1000pips、子だけ残った場合は子建値+1000pips。
   // M15 20SMA - 200pips と比較して、より上にあるSLだけを採用する。
   double candidateSL = 0.0;
   string reason = "";

   if(InpBuy最低保証SLを使う)
   {
      candidateSL = ownOpen + PipsToPrice(InpBuy最低保証SL_pips);
      reason = "Buy最低保証SL 残ポジ建値+" + IntegerToString(InpBuy最低保証SL_pips) + "pips";
   }

   if(InpBuy20SMAトレールを使う)
   {
      double ma20 = GetMA(symbol, InpBuy20SMAトレール時間足, 20, 0);
      if(ma20 > 0.0)
      {
         double smaSL = ma20 - PipsToPrice(InpBuy20SMAトレールバッファ_pips);
         if(candidateSL <= 0.0 || smaSL > candidateSL)
         {
            candidateSL = smaSL;
            reason = "Buy 20SMAトレーリング";
         }
      }
   }

   if(candidateSL > 0.0 && ImproveSL(true, candidateSL, sl) && ValidSLDistance(symbol, true, candidateSL))
      ModifyPositionSLTP(ticket, symbol, candidateSL, tp, reason);

   if(InpBuy20SMA割れ決済を使う)
   {
      datetime trailStart = (datetime)GetGV("TRAIL_START_TIME", parentTicket, 0.0);
      if(trailStart <= 0) trailStart = (datetime)PositionGetInteger(POSITION_TIME);

      if(SMA20BuyExitSignal(symbol, PERIOD_M15, trailStart))
      {
         ClosePositionFull(ticket, "Buy M15 20SMA割れ撤退");
         return;
      }
   }
}

//+------------------------------------------------------------------+
void ManageSellStepTrailing(ulong ticket, ulong parentTicket)
{
   if(!InpSell階段トレールを使う) return;
   if(!PositionSelectByTicket(ticket)) return;
   if(!IsSellPosition()) return;

   double parentOpen = 0.0;
   bool parentIsBuy = false;
   if(!GetParentBasis(parentTicket, parentOpen, parentIsBuy)) return;
   if(parentIsBuy) return;

   string symbol = PositionGetString(POSITION_SYMBOL);
   double profitPips = CurrentProfitPipsByOpen(symbol, false, parentOpen);
   if(profitPips < InpSell階段開始_pips) return;

   int interval = InpSell階段間隔_pips;
   if(interval <= 0) interval = 500;

   int reached = (int)MathFloor(profitPips / interval) * interval;
   int protectPips = reached - InpSell階段戻し幅_pips;
   if(protectPips < Inp建値SLオフセット_pips) protectPips = Inp建値SLオフセット_pips;

   double newSL = parentOpen - PipsToPrice(protectPips);
   double oldSL = PositionGetDouble(POSITION_SL);
   double tp = PositionGetDouble(POSITION_TP);

   if(!ImproveSL(false, newSL, oldSL)) return;
   if(!ValidSLDistance(symbol, false, newSL)) return;

   ModifyPositionSLTP(ticket, symbol, newSL, tp,
                      "Sell階段トレール 親基準+" + IntegerToString(reached) + "pips");
}

//+------------------------------------------------------------------+
void SortWalls(bool isBuy, double &walls[], int n)
{
   for(int i = 0; i < n - 1; i++)
   {
      int best = i;
      for(int j = i + 1; j < n; j++)
      {
         if(isBuy)
         {
            if(walls[j] < walls[best]) best = j;
         }
         else
         {
            if(walls[j] > walls[best]) best = j;
         }
      }
      if(best != i)
      {
         double tmp = walls[i];
         walls[i] = walls[best];
         walls[best] = tmp;
      }
   }
}

//+------------------------------------------------------------------+
int BuildSMA200Walls(string symbol, bool isBuy, double parentOpen, double &groups[])
{
   double raw[];
   ArrayResize(raw, 0);

   if(InpM15_200SMAを見る)
   {
      double v = GetMA(symbol, PERIOD_M15, 200, 0);
      if(v > 0.0 && ((isBuy && v > parentOpen) || (!isBuy && v < parentOpen)))
      {
         int n = ArraySize(raw); ArrayResize(raw, n + 1); raw[n] = v;
      }
   }
   if(InpH1_200SMAを見る)
   {
      double v = GetMA(symbol, PERIOD_H1, 200, 0);
      if(v > 0.0 && ((isBuy && v > parentOpen) || (!isBuy && v < parentOpen)))
      {
         int n = ArraySize(raw); ArrayResize(raw, n + 1); raw[n] = v;
      }
   }
   if(InpH4_200SMAを見る)
   {
      double v = GetMA(symbol, PERIOD_H4, 200, 0);
      if(v > 0.0 && ((isBuy && v > parentOpen) || (!isBuy && v < parentOpen)))
      {
         int n = ArraySize(raw); ArrayResize(raw, n + 1); raw[n] = v;
      }
   }

   int rawN = ArraySize(raw);
   if(rawN <= 0)
   {
      ArrayResize(groups, 0);
      return 0;
   }

   SortWalls(isBuy, raw, rawN);

   ArrayResize(groups, 0);
   double minGap = PipsToPrice(Inp200SMA密集同一壁_pips);

   for(int i = 0; i < rawN; i++)
   {
      int gN = ArraySize(groups);
      if(gN == 0)
      {
         ArrayResize(groups, 1);
         groups[0] = raw[i];
         continue;
      }

      double last = groups[gN - 1];
      if(MathAbs(raw[i] - last) <= minGap)
      {
         // 同じ壁扱い。代表価格は現在価格から近い側のままにする。
         // これで密集200SMAゾーンに入った瞬間に1つの壁として分利する。
      }
      else
      {
         ArrayResize(groups, gN + 1);
         groups[gN] = raw[i];
      }
   }

   return ArraySize(groups);
}

//+------------------------------------------------------------------+
bool PriceTouchedWall(string symbol, bool isBuy, double wallPrice)
{
   double bid = SymbolInfoDouble(symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);
   double buffer = PipsToPrice(Inp200SMAタッチバッファ_pips);

   if(isBuy) return bid >= wallPrice - buffer;
   return ask <= wallPrice + buffer;
}

//+------------------------------------------------------------------+
void ManageSMA200PartialWalls(ulong ticket, ulong parentTicket)
{
   if(!Inp200SMA分利を使う) return;
   if(!PositionSelectByTicket(ticket)) return;

   string symbol = PositionGetString(POSITION_SYMBOL);
   bool isBuy = IsBuyPosition();
   bool isSell = IsSellPosition();
   if(!isBuy && !isSell) return;

   double parentOpen = 0.0;
   bool parentIsBuy = false;
   if(!GetParentBasis(parentTicket, parentOpen, parentIsBuy)) return;
   if(parentIsBuy != isBuy) return;

   double groups[];
   int n = BuildSMA200Walls(symbol, isBuy, parentOpen, groups);
   if(n <= 0) return;

   for(int i = 0; i < n; i++)
   {
      string key = "WALL" + IntegerToString(i + 1);
      if(GetFlag(key, parentTicket)) continue;
      if(!PriceTouchedWall(symbol, isBuy, groups[i])) continue;

      bool isLast = (i == n - 1);
      if(isLast && Inp最後の200SMAで全利確)
      {
         if(ClosePositionFull(ticket, "最終200SMA壁到達 全利確 wall=" + IntegerToString(i + 1)))
            SetFlag(key, parentTicket);
      }
      else
      {
         if(ClosePositionPartial(ticket, Inp200SMA分利率_percent,
                                 "200SMA壁到達 50%分利 wall=" + IntegerToString(i + 1)))
            SetFlag(key, parentTicket);
      }

      // 同じtick/秒で複数壁を連続処理しない
      return;
   }
}

//+------------------------------------------------------------------+
ulong GetActiveManagedTicketForParent(ulong parentTicket)
{
   ulong child = FindChildPositionForParent(parentTicket);
   if(GetFlag("PARENT_CLOSED", parentTicket))
   {
      if(child > 0) return child;
      return 0;
   }

   if(PositionSelectByTicket(parentTicket)) return parentTicket;
   if(child > 0) return child;
   return 0;
}

//+------------------------------------------------------------------+
void ManageTrailingPhase(ulong parentTicket)
{
   if(!GetFlag("TRAIL", parentTicket)) return;

   ulong ticket = GetActiveManagedTicketForParent(parentTicket);
   if(ticket == 0) return;
   if(!PositionSelectByTicket(ticket)) return;

   bool isBuy = IsBuyPosition();
   if(isBuy)
      ManageBuySMA20Trailing(ticket, parentTicket);
   else
      ManageSellStepTrailing(ticket, parentTicket);

   if(PositionSelectByTicket(ticket))
      ManageSMA200PartialWalls(ticket, parentTicket);
}

//+------------------------------------------------------------------+
void ManageParentPosition(ulong parentTicket)
{
   if(!PositionSelectByTicket(parentTicket)) return;
   if(!IsParentPosition()) return;

   EnsureInitialSLForParent(parentTicket);
   if(!PositionSelectByTicket(parentTicket)) return;

   if(!GetFlag("START", parentTicket))
   {
      string symbol = PositionGetString(POSITION_SYMBOL);
      string side = IsBuyPosition() ? "Buy" : "Sell";
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      NotifyMsg("親管理開始 " + symbol + " " + side +
                " ticket=" + IntegerToString((long)parentTicket) +
                " entry=" + DoubleToString(openPrice, (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS)));
      SetFlag("START", parentTicket);
      StoreParentInfo(parentTicket);
   }

   StoreParentInfo(parentTicket);

   // V3.1：既存の同方向ポジションがトレール中でも、
   // 新しく入った裁量ポジションはticket単位で別の親として扱い、
   // その親専用のSL・追加指値・BE/+1500管理を行う。
   PlaceAddLimitIfNeeded(parentTicket);
   FindChildPositionForParent(parentTicket);

   ManageParentBreakeven(parentTicket);
   if(!PositionSelectByTicket(parentTicket)) return;

   ManageParentFixedTakeProfit(parentTicket);
   ManageTrailingPhase(parentTicket);
}

//+------------------------------------------------------------------+
void ManageOrphanChildIfNeeded(ulong childTicket)
{
   if(!PositionSelectByTicket(childTicket)) return;
   if(!IsChildPosition()) return;

   string comment = PositionGetString(POSITION_COMMENT);
   ulong parentTicket = ParentTicketFromComment(comment);
   if(parentTicket == 0) return;

   // 親がまだいるなら親側でまとめて管理する
   if(PositionSelectByTicket(parentTicket)) return;

   // 親+1500後などでトレールフラグが立っている子だけ管理継続
   if(GetFlag("TRAIL", parentTicket))
      ManageTrailingPhase(parentTicket);
}

//+------------------------------------------------------------------+
void ManageAllPositions()
{
   if(g_processing) return;
   g_processing = true;

   trade.SetExpertMagicNumber(InpEAマジック番号);
   trade.SetDeviationInPoints(Inp許容スリッページPoints);

   // まず親ポジを管理
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(!PositionSelectByTicket(ticket)) continue;
      if(!IsManagedPosition()) continue;
      if(IsParentPosition()) ManageParentPosition(ticket);
   }

   // 親が消えた後の子ポジを管理
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(!PositionSelectByTicket(ticket)) continue;
      if(!IsManagedPosition()) continue;
      if(IsChildPosition()) ManageOrphanChildIfNeeded(ticket);
   }

   g_processing = false;
}

//+------------------------------------------------------------------+
void UpdateDashboard()
{
   if(!Inpチャート表示を使う)
   {
      Comment("");
      return;
   }

   string symbol = TargetSymbol();
   double m15_20  = GetMA(symbol, PERIOD_M15, 20, 0);
   double m15_200 = GetMA(symbol, PERIOD_M15, 200, 0);
   double h1_200  = GetMA(symbol, PERIOD_H1, 200, 0);
   double h4_200  = GetMA(symbol, PERIOD_H4, 200, 0);

   string lastTime = "なし";
   if(g_lastActionTime > 0) lastTime = TimeToString(g_lastActionTime, TIME_DATE | TIME_SECONDS);

   int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);

   string txt = "";
   txt += "【Goldストッパー V3 Official】\n";
   txt += "対象: " + symbol + "\n";
   txt += "管理中ポジション: " + IntegerToString(CountManagedPositions()) + " / 最大目安 " + IntegerToString(Inp最大管理ポジション数) + "\n";
   txt += "追加指値: " + OnOff(Inp追加指値を使う) + " / 現在 " + IntegerToString(CountAddPendingOrders()) + " / 最大 " + IntegerToString(Inp最大追加指値数) + "\n";
   txt += "初期SL: " + IntegerToString(Inp初期SL_pips) + "pips / 追加50% / ロット倍率 " + DoubleToString(Inp追加ロット倍率, 2) + "\n";
   txt += "建値: 親+" + IntegerToString(Inp建値判定_pips) + "pips → 親子SL 親±" + IntegerToString(Inp建値SLオフセット_pips) + "pips\n";
   txt += "+1500: 子なし親50% / 子あり親全利確 / TPなし\n";
   txt += "Buy: M15 20SMA-" + IntegerToString(InpBuy20SMAトレールバッファ_pips) + "pips or 残建値+" + IntegerToString(InpBuy最低保証SL_pips) + "pips / Sell: 500pips階段\n";
   txt += "200SMA分利: " + OnOff(Inp200SMA分利を使う) + " / 最後全利確=" + OnOff(Inp最後の200SMAで全利確) + "\n";
   txt += "Timer監視: " + OnOff(Inp1秒タイマー監視を使う) + "\n\n";
   txt += "M15 20SMA: " + DoubleToString(m15_20, digits) + "\n";
   txt += "M15 200SMA: " + DoubleToString(m15_200, digits) + "\n";
   txt += "H1  200SMA: " + DoubleToString(h1_200, digits) + "\n";
   txt += "H4  200SMA: " + DoubleToString(h4_200, digits) + "\n\n";
   txt += "最終アクション: " + lastTime + "\n";
   txt += g_lastAction + "\n";

   Comment(txt);
}

//+------------------------------------------------------------------+
//| Expert initialization                                             |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(InpEAマジック番号);
   trade.SetDeviationInPoints(Inp許容スリッページPoints);

   if(Inp1秒タイマー監視を使う)
      EventSetTimer(1);

   LogMsg("起動しました。対象=" + TargetSymbol());
   LogMsg("V3.1 Official：親基準BE/+1500、子あり親利確、Buy SMA+最低保証SL、Sell階段、200SMA分利、1秒監視");
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(Inp1秒タイマー監視を使う)
      EventKillTimer();
   Comment("");
   LogMsg("停止しました。reason=" + IntegerToString(reason));
}

//+------------------------------------------------------------------+
void OnTick()
{
   ManageAllPositions();
   UpdateDashboard();
}

//+------------------------------------------------------------------+
void OnTimer()
{
   if(!Inp1秒タイマー監視を使う) return;
   ManageAllPositions();
   UpdateDashboard();
}
//+------------------------------------------------------------------+
