package local.go7.sleepwifi

import android.app.Activity
import android.content.SharedPreferences
import android.graphics.Color
import android.graphics.Typeface
import android.net.wifi.WifiManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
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
        line("BOOX GO 7   /   KOREADER                            1.2.1", 12, 0, true)
        line("GO7 Cover Sync", 28, 9, true)
        status = line("", 16, 6)
        rule()
        permit = Switch(this).apply {
            text = "Управление из KOReader"
            setTextColor(Color.BLACK)
            textSize = 17f
            minHeight = dp(48)
            isChecked = pref.getBoolean("enabled", false)
            setOnCheckedChangeListener { _, checked ->
                pref.edit().putBoolean("enabled", checked).commit()
                if (!checked) WifiProvider.execute(applicationContext, "leave", 0)
                refresh()
            }
        }
        add(permit, 6)
        demand = Switch(this).apply {
            text = "Wi-Fi по требованию"
            setTextColor(Color.BLACK)
            textSize = 17f
            minHeight = dp(48)
            isChecked = pref.getBoolean("demand", true)
            setOnCheckedChangeListener { _, checked ->
                pref.edit().putBoolean("demand", checked).commit()
                if (!checked) WifiProvider.execute(applicationContext, "finish", 0)
            }
        }
        add(demand, 0)
        line("Временно включать Wi-Fi для ручной синхронизации, автозагрузки и отправки при закрытии книги.", 14, 0)
        pull = Switch(this).apply {
            text = "Автозагрузка при открытии"
            setTextColor(Color.BLACK)
            textSize = 17f
            minHeight = dp(48)
            isChecked = pref.getBoolean("auto_pull", false)
            setOnCheckedChangeListener { _, checked ->
                pref.edit().putBoolean("auto_pull", checked).commit()
            }
        }
        add(pull, 6)
        line("При открытии EPUB и пробуждении перейти к более позднему месту с другого устройства. Ошибки не прерывают чтение.", 14, 0)
        closePush = Switch(this).apply {
            text = "Отправлять при закрытии книги"
            setTextColor(Color.BLACK)
            textSize = 17f
            minHeight = dp(48)
            isChecked = pref.getBoolean("close_push", false)
            setOnCheckedChangeListener { _, checked ->
                pref.edit().putBoolean("close_push", checked).commit()
            }
        }
        add(closePush, 6)
        line("При выходе в библиотеку или смене книги сохранить прогресс и отправить его на CrossPoint. Без сети позиция останется в очереди. Выключение приостанавливает очередь.", 14, 0)
        sleepWifi = Switch(this).apply {
            text = "Wi-Fi при засыпании"
            setTextColor(Color.BLACK)
            textSize = 17f
            minHeight = dp(48)
            isChecked = pref.getBoolean("sleep_wifi", false)
            setOnCheckedChangeListener { _, checked ->
                pref.edit().putBoolean("sleep_wifi", checked).commit()
                if (!checked) WifiProvider.execute(applicationContext, "sleep_finish", 0)
            }
        }
        add(sleepWifi, 6)
        line("Если Wi-Fi выключен, подключиться при закрытии обложки, сверить и отправить прогресс, затем выключить Wi-Fi. Работает и при засыпании по кнопке или таймеру.", 14, 0)
        line("При подключённой сети отправка работает в обоих режимах. В настройках сна ONYX выберите «Отключить».", 14, 8)
        rule()
        line("Проверка Wi-Fi", 18, 16, true)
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
        line("Последний цикл сна", 17, 15, true)
        history = line("", 15, 6)
        line("При засыпании служба синхронизации удерживает процессор активным до 55 секунд. После обмена служба останавливается. Экран остаётся выключенным. Нет доступа к интернету, файлам и аккаунту.", 13, 18)
    }

    @Suppress("DEPRECATION")
    private fun change(on: Boolean) = try { wifi?.setWifiEnabled(on) == true } catch (e: RuntimeException) { false }

    private fun refresh() {
        val paired = WifiProvider.paired(this)
        permit.isEnabled = paired && !testing && wifi != null
        demand.isEnabled = permit.isEnabled && permit.isChecked
        pull.isEnabled = demand.isEnabled
        closePush.isEnabled = demand.isEnabled
        sleepWifi.isEnabled = permit.isEnabled && permit.isChecked
        val state = wifi?.wifiState
        val on = state == WifiManager.WIFI_STATE_ENABLED
        val off = state == WifiManager.WIFI_STATE_DISABLED
        status.text = (if (paired) "Подпись KOReader проверена" else "Совместимый KOReader не найден") +
            "\nWi-Fi " + (if (on) "включён" else if (off) "выключен" else "меняет состояние")
        test.text = if (testing) "Проверка…" else if (off) "Включить Wi-Fi" else "Выключить на 4 секунды"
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
        detail.text = pref.getString("test","На 4 секунды прервётся связь на всём устройстве. Книги и прогресс не затрагиваются.")
        refresh()
        uiHandler.postDelayed(::refresh, 2500)
    }

    override fun onPause() {
        if (testing) finishTest()
        uiHandler.removeCallbacksAndMessages(null)
        super.onPause()
    }
}
