package local.go7.sleepwifi;
public final class RadioTest implements RadioPolicy.Port {
    boolean enabled=true,interactive=false,up=true,mine=false,ok=true,store=true,wakeMidway;
    int count=0;
    public boolean allowed(){return enabled;}
    public boolean awake(){return interactive;}
    public boolean on(){return up;}
    public boolean owned(){return mine;}
    public boolean remember(boolean value){
        if(!store) return false;
        mine=value;
        if(wakeMidway) interactive=true;
        return true;
    }
    public boolean request(boolean on){
        count++;
        if(ok) up=on;
        return ok;
    }
    private void check(String op,boolean response,boolean radio,boolean owned,int n){
        if(RadioPolicy.run(this,op)!=response || up!=radio || mine!=owned || count!=n)
            throw new AssertionError(op);
        System.out.println("ok "+op+"   Wi-Fi="+up+"   owned="+mine+"   requests="+count);
    }
    public static void main(String[] args) {
        if(!RadioPolicy.current(15000,15000,3,3,15000)
            || RadioPolicy.current(15000,15000,3,3,14999)
            || RadioPolicy.current(15000,0,3,3,15500)
            || RadioPolicy.current(15000,15000,3,4,15500)
            || RadioPolicy.current(15000,19000,3,3,20000)
            || RadioPolicy.current(0,0,3,3,17000)) throw new AssertionError("deadline");
        System.out.println("ok deadline, early, cancelled, rebooted, stale, invalid");
        RadioTest p=new RadioTest();
        p.check("other",false,true,false,0);
        p.enabled=false;
        p.check("off",false,true,false,0);
        p.enabled=true; p.interactive=true;
        p.check("ready",true,true,false,0);
        p.check("off",false,true,false,0);
        p.check("restore",false,true,false,0);
        p.interactive=false; p.up=false;
        p.check("off",false,false,false,0);
        p.interactive=true;
        p.check("restore",false,false,false,0);
        p.up=true; p.interactive=false; p.store=false;
        p.check("off",false,true,false,0);
        p.store=true; p.wakeMidway=true;
        p.check("off",false,true,false,0);
        p.wakeMidway=false; p.interactive=false; p.ok=false;
        p.check("off",false,true,false,1);
        p.ok=true;
        p.check("sleeping",true,true,false,1);
        p.check("off",true,false,true,2);
        p.check("off",false,false,true,2);
        p.check("restore",false,false,true,2);
        p.interactive=true; p.ok=false;
        p.check("restore",false,false,true,3);
        p.ok=true;
        p.check("restore",true,true,false,4);
        p.check("restore",false,true,false,4);
    }
}
