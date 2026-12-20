package local.go7.sleepwifi;

import android.app.AlarmManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;
import android.os.SystemClock;
import android.util.Log;

/** One private alarm per failed sync. No service or periodic poll. */
public final class SleepTimer extends BroadcastReceiver {
    static final String TAG="Go7Cover";
    private static final String ACTION="local.go7.sleepwifi.EXPIRE";
    private static final String ONYX="onyx.action.pm.set.lowwork.wifi.timeout";

    // Only the volatile setting changes. BOOX's persistent default stays at -1.
    static boolean book(Context c, boolean active) {
        if (!"Go7".equals(Build.MODEL) || !"ONYX".equalsIgnoreCase(Build.MANUFACTURER)) return false;
        try {
            c.sendBroadcast(new Intent(ONYX).setPackage("android")
                .addFlags(Intent.FLAG_RECEIVER_REGISTERED_ONLY).putExtra("args_timeout",active?0L:-1L));
            Log.i(TAG,active?"reader foreground":"native sleep");
            return true;
        } catch (RuntimeException ex) {
            Log.w(TAG,"ONYX mode refused");
            return false;
        }
    }

    private static PendingIntent alarm(Context c,long deadline,int flags) {
        Intent i=new Intent(c,SleepTimer.class).setAction(ACTION).putExtra("deadline",deadline);
        return PendingIntent.getBroadcast(c,15,i,flags|PendingIntent.FLAG_IMMUTABLE);
    }
    static void cancel(Context c,SharedPreferences p) {
        if(!p.contains("due")) return;
        p.edit().remove("due").remove("dueBoot").commit();
        PendingIntent old=alarm(c,0,PendingIntent.FLAG_NO_CREATE);
        if(old!=null) {
            c.getSystemService(AlarmManager.class).cancel(old);
            old.cancel();
        }
        Log.i(TAG,"deadline cancelled");
    }
    static boolean schedule(Context c,SharedPreferences p,int boot) {
        cancel(c,p);
        long deadline=SystemClock.elapsedRealtime()+15000;
        if(!p.edit().putLong("due",deadline).putInt("dueBoot",boot).commit()) return false;
        try {
            c.getSystemService(AlarmManager.class).setExactAndAllowWhileIdle(
                AlarmManager.ELAPSED_REALTIME_WAKEUP, deadline,alarm(c,deadline,PendingIntent.FLAG_CANCEL_CURRENT));
            Log.i(TAG,"deadline armed 15000 ms");
            return true;
        } catch(RuntimeException e) {
            cancel(c,p);
            Log.w(TAG,"deadline rejected");
            return false;
        }
    }
    @Override public void onReceive(Context c, Intent i) {
        if(ACTION.equals(i.getAction()))
            WifiProvider.execute(c.getApplicationContext(),"expire",i.getLongExtra("deadline",0));
    }
}
