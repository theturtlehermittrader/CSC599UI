//+------------------------------------------------------------------+
//|                                                tree599_Panel.mqh  |
//|                                                                   |
//|   tree599 v5.2 - on-chart status panel (NFR-8).                   |
//|                                                                   |
//|   OBJ_RECTANGLE_LABEL background + OBJ_LABEL lines.  Not          |
//|   Comment(), which any other EA or script on the chart can        |
//|   silently overwrite.  Objects are namespaced tree599_<magic>_    |
//|   panel_ (NFR-5) and every one of them is deleted in OnDeinit.    |
//|                                                                   |
//|   Updates are event-driven: Flush() writes only the lines that    |
//|   actually changed, and redraws only if something did.            |
//|                                                                   |
//|   Copyright 2026, OGHENEKOHWO, Oghenevwoke Oghenemaro             |
//+------------------------------------------------------------------+
#ifndef TREE599_PANEL_MQH
#define TREE599_PANEL_MQH

#include "tree599_Defs.mqh"

//--- DEFECT FIXED v5.2.  v5.1 declared 12 lines while DrawLive() wrote
//--- up to line 15, and SetLine() silently discards any index at or
//--- above the cap - so the risk, breaker and bar-time rows never
//--- appeared on any v5.1 chart.  v5.2 adds four more rows (the bias
//--- on both timeframes, the routing, the pinned engine version and
//--- the instrumentation line, per NFR-8b/8c and BLD Part A), so the
//--- cap is raised and the writer is now bounds-checked out loud.
#define T599_PANEL_LINES  20

//+------------------------------------------------------------------+
class CPanel
  {
private:
   long              m_chart;
   string            m_prefix;
   bool              m_enabled;
   bool              m_created;

   int               m_x, m_y, m_w, m_lineH, m_fontSize;
   string            m_font;
   color             m_bg, m_border;

   string            m_text[T599_PANEL_LINES];
   color             m_col [T599_PANEL_LINES];
   string            m_shownText[T599_PANEL_LINES];
   color             m_shownCol [T599_PANEL_LINES];

public:
                     CPanel(void);
   void              Enable(const bool on) { m_enabled = on; }
   bool              Create(const long magic, const int x = 12, const int y = 20, const int w = 320);
   void              SetLine(const int i, const string txt, const color c);
   void              Flush(void);
   void              Destroy(void);
  };

//+------------------------------------------------------------------+
CPanel::CPanel(void)
  {
   m_chart    = 0;
   m_prefix   = "";
   m_enabled  = true;
   m_created  = false;
   m_x        = 12;
   m_y        = 20;
   m_w        = 320;
   m_lineH    = 15;
   m_fontSize = 8;
   m_font     = "Consolas";
   m_bg       = C'22,26,31';
   m_border   = C'70,78,88';

   for(int i = 0; i < T599_PANEL_LINES; i++)
     {
      m_text[i]      = "";
      m_col[i]       = clrSilver;
      m_shownText[i] = "~UNSET~";
      m_shownCol[i]  = clrNONE;
     }
  }

//+------------------------------------------------------------------+
bool CPanel::Create(const long magic, const int x, const int y, const int w)
  {
   if(!m_enabled) return(true);

   m_chart  = 0;
   m_x      = x;
   m_y      = y;
   m_w      = w;
   m_prefix = T599_NAME + "_" + IntegerToString(magic) + "_panel_";   // NFR-5

   const int h  = T599_PANEL_LINES * m_lineH + 12;
   const string bg = m_prefix + "bg";

   ObjectCreate(m_chart, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(m_chart, bg, OBJPROP_CORNER,      CORNER_LEFT_UPPER);
   ObjectSetInteger(m_chart, bg, OBJPROP_XDISTANCE,   m_x - 8);
   ObjectSetInteger(m_chart, bg, OBJPROP_YDISTANCE,   m_y - 8);
   ObjectSetInteger(m_chart, bg, OBJPROP_XSIZE,       m_w);
   ObjectSetInteger(m_chart, bg, OBJPROP_YSIZE,       h);
   ObjectSetInteger(m_chart, bg, OBJPROP_BGCOLOR,     m_bg);
   ObjectSetInteger(m_chart, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(m_chart, bg, OBJPROP_COLOR,       m_border);
   ObjectSetInteger(m_chart, bg, OBJPROP_BACK,        false);
   ObjectSetInteger(m_chart, bg, OBJPROP_SELECTABLE,  false);
   ObjectSetInteger(m_chart, bg, OBJPROP_HIDDEN,      true);
   ObjectSetInteger(m_chart, bg, OBJPROP_ZORDER,      0);

   for(int i = 0; i < T599_PANEL_LINES; i++)
     {
      const string nm = m_prefix + "l" + IntegerToString(i);
      ObjectCreate(m_chart, nm, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(m_chart, nm, OBJPROP_CORNER,     CORNER_LEFT_UPPER);
      ObjectSetInteger(m_chart, nm, OBJPROP_XDISTANCE,  m_x);
      ObjectSetInteger(m_chart, nm, OBJPROP_YDISTANCE,  m_y + i * m_lineH);
      ObjectSetString (m_chart, nm, OBJPROP_FONT,       m_font);
      ObjectSetInteger(m_chart, nm, OBJPROP_FONTSIZE,   m_fontSize);
      ObjectSetInteger(m_chart, nm, OBJPROP_COLOR,      clrSilver);
      ObjectSetString (m_chart, nm, OBJPROP_TEXT,       "");
      ObjectSetInteger(m_chart, nm, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(m_chart, nm, OBJPROP_HIDDEN,     true);
      ObjectSetInteger(m_chart, nm, OBJPROP_ZORDER,     1);

      m_shownText[i] = "~UNSET~";                    // force the first write
     }

   m_created = true;
   ChartRedraw(m_chart);
   return(true);
  }

//+------------------------------------------------------------------+
void CPanel::SetLine(const int i, const string txt, const color c)
  {
   if(i < 0 || i >= T599_PANEL_LINES)
     {
      //--- fail loud rather than silently dropping a row, which is how
      //--- the v5.1 defect survived a full build unnoticed.
      static bool warned = false;
      if(!warned)
        {
         warned = true;
         Print("[", T599_NAME, "][NFR-8] panel line ", i,
               " is outside the ", T599_PANEL_LINES,
               "-line panel and was DISCARDED. Raise T599_PANEL_LINES.");
        }
      return;
     }
   m_text[i] = txt;
   m_col[i]  = c;
  }

//+------------------------------------------------------------------+
//| NFR-8 : write only what changed; redraw only if anything did.     |
//+------------------------------------------------------------------+
void CPanel::Flush(void)
  {
   if(!m_enabled || !m_created) return;

   bool changed = false;
   for(int i = 0; i < T599_PANEL_LINES; i++)
     {
      if(m_text[i] == m_shownText[i] && m_col[i] == m_shownCol[i]) continue;

      const string nm = m_prefix + "l" + IntegerToString(i);
      ObjectSetString (m_chart, nm, OBJPROP_TEXT,  m_text[i]);
      ObjectSetInteger(m_chart, nm, OBJPROP_COLOR, m_col[i]);

      m_shownText[i] = m_text[i];
      m_shownCol[i]  = m_col[i];
      changed = true;
     }

   if(changed) ChartRedraw(m_chart);
  }

//+------------------------------------------------------------------+
void CPanel::Destroy(void)
  {
   if(m_prefix == "") return;
   ObjectsDeleteAll(m_chart, m_prefix, 0, -1);
   ChartRedraw(m_chart);
   m_created = false;
  }

#endif // TREE599_PANEL_MQH
//+------------------------------------------------------------------+
