package com.example.money_manager

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider

class MoneyWidgetProvider : HomeWidgetProvider() {
    override fun onEnabled(context: Context) {
        super.onEnabled(context)
        scheduleMidnightRefresh(context)
    }

    override fun onDisabled(context: Context) {
        super.onDisabled(context)
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        alarms.cancel(midnightIntent(context))
    }

    // The date check only runs when the widget is drawn, so draw it again just after midnight.
    private fun scheduleMidnightRefresh(context: Context) {
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val next = java.time.LocalDate.now().plusDays(1).atStartOfDay(java.time.ZoneId.systemDefault())
            .plusSeconds(5).toInstant().toEpochMilli()
        // An inexact alarm needs no special permission; a few minutes of delay is harmless here.
        alarms.set(AlarmManager.RTC, next, midnightIntent(context))
    }

    private fun midnightIntent(context: Context): PendingIntent {
        val ids = AppWidgetManager.getInstance(context)
            .getAppWidgetIds(ComponentName(context, MoneyWidgetProvider::class.java))
        val intent = Intent(context, MoneyWidgetProvider::class.java).apply {
            action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
        }
        return PendingIntent.getBroadcast(
            context, 99, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        scheduleMidnightRefresh(context)
        // The user can choose to keep the figure off the home screen (audit v2 No. 15).
        val hideFigures = widgetData.getBoolean("widget_hide_figures", false)
        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.money_widget_layout).apply {
                val netWorth = widgetData.getString("net_worth", "$0.00")
                // The amount is only today's if it was stored today; otherwise show a dash.
                val storedOn = widgetData.getString("today_spend_date", null)
                val todaySpend = if (hideFigures) {
                    "••••••"
                } else if (storedOn == java.time.LocalDate.now().toString()) {
                    widgetData.getString("today_spend", "$0.00")
                } else {
                    "—"
                }
                
                // Set text views. If formatting isn't prefixing currency, we add it.
                // We fallback to standard formatting
                setTextViewText(R.id.widget_net_worth, netWorth)
                setTextViewText(R.id.widget_today_spend, todaySpend)
            }
            
            // Allow tap on widget to open app
            val intent = android.content.Intent(context, MainActivity::class.java)
            val pendingIntent = android.app.PendingIntent.getActivity(
                context,
                0,
                intent,
                android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_title, pendingIntent)

            // Setup PendingIntents for Quick Actions
            val expenseIntent = android.content.Intent(context, MainActivity::class.java).apply {
                putExtra("action_type", "add_expense")
            }
            val pendingExpense = android.app.PendingIntent.getActivity(
                context,
                1,
                expenseIntent,
                android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.btn_widget_expense, pendingExpense)

            val incomeIntent = android.content.Intent(context, MainActivity::class.java).apply {
                putExtra("action_type", "add_income")
            }
            val pendingIncome = android.app.PendingIntent.getActivity(
                context,
                2,
                incomeIntent,
                android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.btn_widget_income, pendingIncome)

            val transferIntent = android.content.Intent(context, MainActivity::class.java).apply {
                putExtra("action_type", "add_transfer")
            }
            val pendingTransfer = android.app.PendingIntent.getActivity(
                context,
                3,
                transferIntent,
                android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.btn_widget_transfer, pendingTransfer)
            
            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
