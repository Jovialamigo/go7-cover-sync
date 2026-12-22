package local.go7.sleepwifi

import android.app.Activity
import android.app.AlertDialog
import android.content.SharedPreferences
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.InsetDrawable
import android.net.wifi.WifiManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView
import kotlin.math.roundToInt

class MainActivity : Activity() {
    private val uiHandler = Handler(Looper.getMainLooper())
    private var wifi: WifiManager? = null
    private lateinit var pref: SharedPreferences
    private lateinit var stack: LinearLayout
    private lateinit var status: TextView
    private lateinit var history: TextView
    private lateinit var detail: TextView
    private lateinit var permit: Switch
    private lateinit var demand: Switch
    private lateinit var pull: Switch
    private lateinit var conflicts: Switch
    private lateinit var closePush: Switch
    private lateinit var sleepWifi: Switch
    private lateinit var test: Button
    private var testing = false
    private var observed = false

    private fun dp(n: Int) = (n * resources.displayMetrics.density).roundToInt()

    private fun add(v: View, top: Int) {
        stack.addView(v, LinearLayout.LayoutParams(-1, -2).apply {topMargin = dp(top)})
    }

    private fun line(str: String, size: Int, margin: Int, bold: Boolean = false) = TextView(this).apply {
        text = str
        setTextColor(Color.BLACK)
        textSize = size.toFloat()
        if (bold) setTypeface(Typeface.DEFAULT_BOLD)
        setLineSpacing(dp(2).toFloat(), 1f)
        add(this, margin)
    }

    private fun rule() {
        val divider = View(this)
        divider.setBackgroundColor(Color.BLACK)
        add(divider, 19)
        divider.layoutParams.height = dp(1)
    }

    private fun setting(
        key: String, title: String, summary: String, explanation: String,
        defaultOn: Boolean = false, onChange: ((Boolean) -> Unit)? = null
    ): Switch {
        val row = LinearLayout(this).apply { gravity = Gravity.CENTER_VERTICAL }
        val toggle = Switch(this).apply {
            contentDescription = title
            minHeight = dp(48)
            minWidth = dp(48)
            isChecked = pref.getBoolean(key, defaultOn)
            setOnCheckedChangeListener { _, checked ->
                pref.edit().putBoolean(key, checked).commit()
                onChange?.invoke(checked)
            }
        }
        val label = TextView(this).apply {
            text = title
            setTextColor(Color.BLACK)
            textSize = 17f
            typeface = Typeface.DEFAULT_BOLD
            minHeight = dp(48)
            gravity = Gravity.CENTER_VERTICAL
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            setOnClickListener { if (toggle.isEnabled) toggle.performClick() }
        }
        // Help stays available even when the main switch disables the other controls.
        val help = Button(this).apply {
            text = "?"
            contentDescription = "Справка. $title"
            setTextColor(Color.BLACK)
            textSize = 16f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            stateListAnimator = null
            val circle = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.WHITE)
                setStroke(dp(1), Color.BLACK)
            }
            background = InsetDrawable(circle, dp(10))
            setPadding(0, 0, 0, 0)
            setOnClickListener {
                AlertDialog.Builder(this@MainActivity)
                    .setTitle(title)
                    .setMessage(explanation)
                    .setPositiveButton("Понятно", null)
                    .show()
            }
        }
        row.addView(label, LinearLayout.LayoutParams(0, -2, 1f))
        row.addView(help, dp(48), dp(48))
        row.addView(toggle)
        add(row, 6)
        line(summary, 15, 0)
        return toggle
    }

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        wifi = applicationContext.getSystemService(WifiManager::class.java)
        pref = WifiProvider.prefs(this)
        val scroll = ScrollView(this)
        scroll.setBackgroundColor(Color.WHITE)
        stack = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(24), dp(22), dp(24), dp(26))
        }
        scroll.addView(stack)
        setContentView(scroll)
        val version = packageManager.getPackageInfo(packageName, 0).versionName
        line("BOOX GO 7   /   KOREADER   •   $version", 12, 0, true)
        line("GO7 Cover Sync", 28, 8, true)
        status = line("", 16, 5)
        rule()
        permit = setting(
            "enabled", "Управление из KOReader",
            "Главный переключатель. Разрешает KOReader управлять Wi-Fi и синхронизировать прогресс при засыпании.",
            "Включите, чтобы пользоваться остальными настройками и управлять Wi-Fi жестами в KOReader. Нужен Lua-патч GO7 Cover Sync.\n\n" +
                "Если выключить, автоматические действия GO7 остановятся. Положения остальных переключателей сохранятся.\n\n" +
                "С CrossPoint связывается сам KOReader. Приложение GO7 не читает книги и не получает пароль."
        ) { checked ->
            if (!checked) WifiProvider.execute(applicationContext, "leave", 0)
            refresh()
        }
        demand = setting(
            "demand", "Wi-Fi по требованию",
            "Пока BOOX не спит, KOReader включит Wi-Fi на время синхронизации. Если сеть уже включена, она останется включённой.",
            "Например, вы читаете без сети и выбираете «Сравнить прогресс». BOOX подключится к знакомой сети и выключит Wi-Fi после проверки.\n\n" +
                "Это работает и для ручной синхронизации, автозагрузки и отправки при выходе из книги.\n\n" +
                "Если выключить, для этих действий понадобится уже включённый Wi-Fi. Подключение при закрытии обложки настраивается отдельно.",
            defaultOn = true
        ) { checked ->
            if (!checked) WifiProvider.execute(applicationContext, "finish", 0)
        }
        pull = setting(
            "auto_pull", "Автозагрузка при открытии",
            "Если вы прочитали дальше на другом устройстве, BOOX перейдёт к этому месту при открытии книги или пробуждении.",
            "Например, вы продолжили чтение на другом устройстве и отправили прогресс на CrossPoint. Когда вы откроете этот EPUB на BOOX или разбудите читалку с открытой книгой, KOReader проверит позицию.\n\n" +
                "Автозагрузка переносит только вперёд. Если вы уже перелистнули страницу, переход отменяется.\n\n" +
                "Выключите, если хотите выбирать позицию вручную через «Сравнить прогресс». Отправка с BOOX продолжит работать."
        ) { refresh() }
        conflicts = setting(
            "show_conflicts", "Показывать конфликты при открытии",
            "Если оба устройства изменили позицию или CrossPoint предлагает вернуться назад, KOReader предложит выбор. Нужна автозагрузка.",
            "Например, вы читали без сети на BOOX и продвинулись на другом устройстве. При открытии книги или пробуждении появится окно «Конфликт прогресса».\n\n" +
                "Можно открыть место с CrossPoint, отправить позицию BOOX или нажать «Отмена». Тот же конфликт повторно не появится, пока данные не изменятся.\n\n" +
                "Если выключить, спорные позиции можно сравнить вручную. Без автозагрузки автоматической проверки нет.",
            defaultOn = true
        )
        closePush = setting(
            "close_push", "Отправлять при закрытии книги",
            "При выходе в библиотеку или смене книги KOReader отправит прогресс на CrossPoint. Без сети сохранит его в очереди.",
            "Например, вы вышли из первой книги и сразу открыли вторую. Если вы продвинулись вперёд, KOReader отправит позицию первой книги в фоне.\n\n" +
                "Без сети запись сохранится для следующей попытки. Если на CrossPoint уже другое место, откройте книгу и выберите «Сравнить прогресс».\n\n" +
                "Если выключить, очередь приостановится. Отправка при закрытии обложки работает отдельно."
        )
        sleepWifi = setting(
            "sleep_wifi", "Wi-Fi при засыпании",
            "Если закрыть обложку с открытой книгой, BOOX временно включит Wi-Fi для отправки прогресса. При включённой сети отправка работает и без этой опции.",
            "Если Wi-Fi выключен, BOOX включит его при засыпании, сверит прогресс с CrossPoint и после обмена снова выключит Wi-Fi. Это работает при закрытии обложки, по кнопке питания и по таймеру сна.\n\n" +
                "Если выключить эту настройку, отправка перед сном будет работать только с уже включённым Wi-Fi. Такую сеть BOOX отключит на время сна и восстановит при пробуждении.\n\n" +
                "В настройках питания ONYX выберите «Состояние Wi-Fi в спящем режиме → Отключить»."
        ) { checked ->
            if (!checked) WifiProvider.execute(applicationContext, "sleep_finish", 0)
        }
        rule()
        line("Проверка Wi-Fi", 18, 16, true)
        line("Тест выключит Wi-Fi на всём BOOX на 4 секунды и включит обратно. Прогресс не отправляется.", 15, 5)
        detail = line("", 15, 5)
        test = Button(this).apply {
            isAllCaps = false
            setTextColor(Color.WHITE)
            setBackgroundColor(Color.BLACK)
            textSize = 16f
            minHeight = dp(52)
            setOnClickListener {
                val w = wifi ?: return@setOnClickListener
                if (testing) return@setOnClickListener
                if (w.wifiState == WifiManager.WIFI_STATE_DISABLED) {
                    detail.text = if (change(true)) "Запрошено включение Wi-Fi." else "Включите Wi-Fi в настройках BOOX."
                    uiHandler.postDelayed(::refresh, 2500)
                } else if (w.isWifiEnabled) begin() else refresh()
            }
        }
        add(test, 12)
        rule()
        line("Wi-Fi во время последнего сна", 18, 15, true)
        line("Здесь видны команды Wi-Fi. Чтобы проверить, сохранилось ли место на CrossPoint, выберите «Сравнить прогресс» в KOReader.", 15, 5)
        history = line("", 15, 6)
        line("При засыпании GO7 даёт KOReader до 55 секунд на синхронизацию с выключенным экраном. После обмена служба останавливается.", 14, 14)
    }

    @Suppress("DEPRECATION")
    private fun change(on: Boolean) = try { wifi?.setWifiEnabled(on) == true } catch (e: RuntimeException) { false }

    private fun refresh() {
        val paired = WifiProvider.paired(this)
        permit.isEnabled = paired && !testing && wifi != null
        demand.isEnabled = permit.isEnabled && permit.isChecked
        pull.isEnabled = demand.isEnabled
        conflicts.isEnabled = pull.isEnabled && pull.isChecked
        closePush.isEnabled = demand.isEnabled
        sleepWifi.isEnabled = permit.isEnabled && permit.isChecked
        val state = wifi?.wifiState
        val on = state == WifiManager.WIFI_STATE_ENABLED
        val off = state == WifiManager.WIFI_STATE_DISABLED
        status.text = (if (paired) "KOReader проверен" else "Совместимый KOReader не найден") +
            "   •   Wi-Fi " + (if (on) "включён" else if (off) "выключен" else "меняет состояние")
        test.text = if (testing) "Проверка…" else if (off) "Включить Wi-Fi для проверки" else "Проверить Wi-Fi"
        test.isEnabled = !testing && (on||off)
        history.text = pref.getString("off","Команд пока не было.") + "\n" + pref.getString("wake","")
    }

    private fun begin() {
        if (!change(false)) {
            detail.text = "Android отклонил запрос. Не включайте патч."
            return
        }
        testing = true
        observed = false
        detail.text = "Проверяю отключение. Оставьте экран открытым."
        refresh()
        uiHandler.postDelayed({
            observed = wifi?.wifiState == WifiManager.WIFI_STATE_DISABLED
            refresh()
        }, 3000)
        uiHandler.postDelayed(::finishTest, 4000)
    }

    private fun finishTest() {
        if (!testing) return
        testing = false
        observed = observed || wifi?.wifiState == WifiManager.WIFI_STATE_DISABLED
        val accepted = change(true)
        detail.text = if (accepted) "Проверяю включение…" else "Проверьте Wi-Fi в настройках BOOX."
        uiHandler.postDelayed({
            refresh()
            val result = if (observed && wifi?.isWifiEnabled == true) "Проверка пройдена. Wi-Fi выключился и включился." else "Проверка не пройдена. Проверьте Wi-Fi вручную."
            detail.text = result
            pref.edit().putString("test", result).apply()
        }, 4000)
    }

    override fun onResume() {
        super.onResume()
        detail.text = pref.getString("test", "")
        refresh()
        uiHandler.postDelayed(::refresh, 2500)
    }

    override fun onPause() {
        if (testing) finishTest()
        uiHandler.removeCallbacksAndMessages(null)
        super.onPause()
    }
}
