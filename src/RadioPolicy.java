package local.go7.sleepwifi;

// Pure state machine. No service, alarm or network access.
final class RadioPolicy {
    interface Port {
        boolean allowed();
        boolean awake();
        boolean on();
        boolean owned();
        boolean remember(boolean value);
        boolean request(boolean on);
    }
    static boolean current(long token,long due,int scheduledBoot,int boot,long now) {
        return token>0 && token==due && scheduledBoot==boot && boot>=0 && now>=due;
    }
    static boolean run(Port p, String op) {
        if ("ready".equals(op)) return p.allowed() && p.awake() && p.on();
        if ("sleeping".equals(op)) return p.allowed() && !p.awake() && p.on();
        if ("restore".equals(op)) {
            if (!p.owned() || !p.awake()) return false;
            if (!p.on() && !p.request(true)) return false;
            return p.remember(false);
        }
        if (!"off".equals(op) || !p.allowed() || p.awake() || !p.on()) return false;
        if (!p.remember(true)) return false;
        boolean accepted=false;
        try {
            accepted=!p.awake() && p.request(false);
            return accepted;
        } finally {
            if (!accepted) p.remember(false);
        }
    }
}
