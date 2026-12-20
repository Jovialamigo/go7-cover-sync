package local.go7.sleepwifi;

import android.app.Activity;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.graphics.Typeface;
import android.net.wifi.WifiManager;
import android.os.Bundle;
import android.os.Handler;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.Switch;
import android.widget.TextView;

/** Local controls only. Opening this screen never initiates a test. */
public final class MainActivity extends Activity {
    private final Handler handler=new Handler();
    private WifiManager wifi;
    private SharedPreferences pref;
    private LinearLayout stack;
    private TextView status,history,detail;
    private Switch permit;
    private Button test;
    private boolean testing,observed;
    private int dp(int n) { return Math.round(n*getResources().getDisplayMetrics().density); }
    private void add(View v,int top) {
        LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(-1,-2);
        lp.topMargin=dp(top);
        stack.addView(v,lp);
    }
    private TextView line(String str,int size,int margin,boolean bold) {
        TextView v=new TextView(this);
        v.setText(str); v.setTextColor(Color.BLACK); v.setTextSize(size);
        if(bold) v.setTypeface(Typeface.DEFAULT_BOLD);
        v.setLineSpacing(dp(2),1);
        add(v,margin);
        return v;
    }
    private void rule() {
        View divider=new View(this);
        divider.setBackgroundColor(Color.BLACK);
        add(divider,19);
        divider.getLayoutParams().height=dp(1);
    }
    @Override public void onCreate(Bundle b) {
        super.onCreate(b);
        wifi=getApplicationContext().getSystemService(WifiManager.class);
        pref=WifiProvider.prefs(this);
        ScrollView scroll=new ScrollView(this);
        scroll.setBackgroundColor(Color.WHITE);
        stack=new LinearLayout(this);
        stack.setOrientation(LinearLayout.VERTICAL);
        stack.setPadding(dp(24),dp(22),dp(24),dp(26));
        scroll.addView(stack);
        setContentView(scroll);
        line("BOOX GO 7   /   KOREADER                            0.3",12,0,true);
        line("GO7 Cover Sync",28,9,true);
        status=line("",16,6,false);
        rule();
        permit=new Switch(this);
        permit.setText("Управление из KOReader");
        permit.setTextColor(Color.BLACK); permit.setTextSize(17); permit.setMinHeight(dp(48));
        permit.setChecked(pref.getBoolean("enabled",false));
        permit.setOnCheckedChangeListener((v,checked) -> {
            pref.edit().putBoolean("enabled",checked).commit();
            if(!checked) WifiProvider.execute(getApplicationContext(),"leave",0);
        });
        add(permit,6);
        line("В книге Wi-Fi выключается после сверки с CrossPoint, при ошибке — через 15 секунд. При раннем пробуждении таймер отменяется. Вне книги сетью управляет BOOX. В настройках сна выберите «Отключить».",15,4,false);
        rule();
        line("Проверка Wi-Fi",18,16,true);
        detail=line("",15,5,false);
        test=new Button(this);
        test.setAllCaps(false); test.setTextColor(Color.WHITE); test.setBackgroundColor(Color.BLACK);
        test.setTextSize(16); test.setMinHeight(dp(52));
        test.setOnClickListener(v -> {
            if(wifi==null || testing) return;
            if(wifi.getWifiState()==WifiManager.WIFI_STATE_DISABLED) {
                detail.setText(change(true)?"Запрошено включение Wi-Fi.":"Включите Wi-Fi в настройках BOOX.");
                handler.postDelayed(this::refresh,2500);
            } else if(wifi.isWifiEnabled()) begin();
            else refresh();
        });
        add(test,12);
        rule();
        line("Последний цикл сна",17,15,true);
        history=line("",15,6,false);
        line("Только управление Wi-Fi. Без доступа к интернету, файлам и аккаунту.",13,18,false);
    }
    @SuppressWarnings("deprecation") private boolean change(boolean on) {
        try { return wifi.setWifiEnabled(on); }
        catch (RuntimeException e) { return false; }
    }
    private void refresh() {
        boolean paired=WifiProvider.paired(this);
        permit.setEnabled(paired && !testing && wifi!=null);
        int state=wifi==null?WifiManager.WIFI_STATE_UNKNOWN:wifi.getWifiState();
        boolean on=state==WifiManager.WIFI_STATE_ENABLED;
        boolean off=state==WifiManager.WIFI_STATE_DISABLED;
        status.setText((paired?"Подпись KOReader проверена":"Совместимый KOReader не найден")
            +"\nWi-Fi "+(on?"включён":off?"выключен":"меняет состояние"));
        test.setText(testing?"Проверка…":off?"Включить Wi-Fi":"Выключить на 4 секунды");
        test.setEnabled(!testing && (on||off));
        history.setText(pref.getString("off","Команд пока не было.")+"\n"+pref.getString("wake",""));
    }
    private void begin() {
        if(!change(false)) { detail.setText("Android отклонил запрос. Не включайте патч."); return; }
        testing=true;
        observed=false;
        detail.setText("Проверяю отключение. Оставьте экран открытым.");
        refresh();
        handler.postDelayed(() -> {
            observed=wifi.getWifiState()==WifiManager.WIFI_STATE_DISABLED;
            refresh();
        },3000);
        handler.postDelayed(this::finishTest,4000);
    }
    private void finishTest() {
        if(!testing) return;
        observed|=wifi.getWifiState()==WifiManager.WIFI_STATE_DISABLED;
        boolean accepted=change(true);
        testing=false;
        detail.setText(accepted?"Проверяю включение…":"Проверьте Wi-Fi в настройках BOOX.");
        handler.postDelayed(() -> {
            refresh();
            String result=observed && wifi.isWifiEnabled()?"Проверка пройдена. Wi-Fi выключился и включился.":"Проверка не пройдена. Проверьте Wi-Fi вручную.";
            detail.setText(result);
            pref.edit().putString("test",result).apply();
        },4000);
    }
    @Override protected void onResume() {
        super.onResume();
        detail.setText(pref.getString("test","На 4 секунды прервётся связь на всём устройстве. Книги и прогресс не затрагиваются."));
        refresh();
        handler.postDelayed(this::refresh,2500);
    }
    @Override protected void onPause() {
        if(testing) finishTest();
        handler.removeCallbacksAndMessages(null);
        super.onPause();
    }
}
