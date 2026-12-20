package local.go7.sleepwifi;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.net.Uri;
import android.net.wifi.WifiManager;
import android.os.Binder;
import android.os.Bundle;
import android.os.SystemClock;
import android.util.Log;
import android.os.PowerManager;
import android.provider.Settings;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

public final class WifiProvider extends ContentProvider {
    static final String READER = "org.koreader.launcher";
    // Public signing certificate of the installed KOReader. Changes require a new build.
    private static final String CERT =
        "fd492a4fe001f17058b826da4358a1dceac38d26686f342522c5a497bcd4dccc";

    static boolean paired(Context ctx) {
        byte[] cert=new byte[32];
        for (int i=0;i<32;i++) cert[i]=(byte)Integer.parseInt(CERT.substring(i*2,i*2+2),16);
        return ctx.getPackageManager().hasSigningCertificate(READER,cert,PackageManager.CERT_INPUT_SHA256);
    }
    static SharedPreferences prefs(Context ctx) {
        return ctx.getSharedPreferences("wifi",Context.MODE_PRIVATE);
    }
    static String time() {
        return new SimpleDateFormat("HH:mm:ss",Locale.ROOT).format(new Date());
    }
    @Override public boolean onCreate() { return true; }
    @Override public synchronized Bundle call(String op,String arg,Bundle extras) {
        final Context ctx=getContext().getApplicationContext();
        if (!READER.equals(getCallingPackage()) || !paired(ctx))
            throw new SecurityException("Only paired KOReader may call this provider");
        if (arg!=null || extras!=null || !("sleeping".equals(op)||"ready".equals(op)||"off".equals(op)||"restore".equals(op)
            ||"enter".equals(op)||"leave".equals(op)||"delay".equals(op)))
            throw new IllegalArgumentException("Invalid command");
        long token=Binder.clearCallingIdentity();
        try {
            Bundle result=new Bundle();
            result.putBoolean("ok",execute(ctx,op,0));
            return result;
        } finally { Binder.restoreCallingIdentity(token); }
    }

    static synchronized boolean execute(Context ctx,String op,long deadline) {
            final SharedPreferences pref=prefs(ctx);
            final WifiManager wifi=ctx.getSystemService(WifiManager.class);
            final PowerManager power=ctx.getSystemService(PowerManager.class);
            final int boot=Settings.Global.getInt(ctx.getContentResolver(),Settings.Global.BOOT_COUNT,-1);
            if (wifi==null || power==null || boot<0) return false;
            RadioPolicy.Port port=new RadioPolicy.Port() {
                public boolean allowed() { return pref.getBoolean("enabled",false); }
                public boolean awake() { return power.isInteractive(); }
                public boolean on() { return wifi.getWifiState()==WifiManager.WIFI_STATE_ENABLED; }
                public boolean owned() { return pref.getInt("boot",-1)==boot; }
                public boolean remember(boolean value) {
                    return pref.edit().putInt("boot",value?boot:-1).commit();
                }
                @SuppressWarnings("deprecation") public boolean request(boolean on) {
                    try { return wifi.setWifiEnabled(on); }
                    catch (SecurityException e) { return false; }
                }
            };
            if ("leave".equals(op)) {
                SleepTimer.cancel(ctx,pref);
                return SleepTimer.book(ctx,false);
            }
            if ("enter".equals(op)) {
                if (!port.awake() || !port.allowed()) return false;
                SleepTimer.cancel(ctx,pref);
                return SleepTimer.book(ctx,true);
            }
            if ("delay".equals(op)) {
                return RadioPolicy.run(port,"sleeping") && !port.owned()
                    && SleepTimer.schedule(ctx,pref,boot);
            }
            boolean expired="expire".equals(op);
            if (expired) {
                if (!RadioPolicy.current(deadline,pref.getLong("due",0),
                        pref.getInt("dueBoot",-1),boot,SystemClock.elapsedRealtime())) return false;
                pref.edit().remove("due").remove("dueBoot").commit();
                if (port.owned() || !RadioPolicy.run(port,"sleeping")) return false;
                op="off";
            }
            if ("off".equals(op) || ("restore".equals(op) && port.awake())) SleepTimer.cancel(ctx,pref);
            boolean previouslyOwned=port.owned();
            boolean wasOff=wifi.getWifiState()==WifiManager.WIFI_STATE_DISABLED;
            boolean ok=RadioPolicy.run(port,op);
            if ("off".equals(op)) {
                Log.i(SleepTimer.TAG,(expired?"delayed":"immediate")+" off="+ok);
                pref.edit().putString("off",time()+(expired?"  Через 15 с.":"")+(ok?"  Запрос отключения принят":"  Отключение отклонено"))
                    .remove("wake").commit();
            } else if ("restore".equals(op) && previouslyOwned) {
                String note=wasOff?"  Wi-Fi был выключен":"  Отключение не подтверждено";
                if (!ok) note+=". Проверьте сеть";
                pref.edit().putString("wake",time()+note).commit();
            }
            return ok;
    }
    @Override public String getType(Uri uri) { return null; }
    @Override public Cursor query(Uri u,String[] p,String w,String[] a,String s) { return null; }
    @Override public Uri insert(Uri u,ContentValues v) { return null; }
    @Override public int delete(Uri u,String w,String[] a) { return 0; }
    @Override public int update(Uri u,ContentValues v,String w,String[] a) { return 0; }
}
