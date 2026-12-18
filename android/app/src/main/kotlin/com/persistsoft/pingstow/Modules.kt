package com.persistsoft.pingstow

import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.*
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.TrafficStats
import android.os.*
import java.util.concurrent.Executors

internal object Modules {
    val names=listOf("system","apps","network","device","developer")
    private lateinit var app:Context
    private val worker=Executors.newSingleThreadExecutor()
    private val main=Handler(Looper.getMainLooper())
    private var lastBytes=-1L
    private var lastTransport=""
    private var lastUsage=0L
    private var registered=false
    private var lastBattery=""
    private var epoch=0
    fun attach(c:Context){
        if(::app.isInitialized)return
        app=c.applicationContext
        configure()
    }
    fun enabled(c:Context,kind:String)=Archive.prefs(c).getBoolean("mod_$kind",false)
    fun usageAllowed(c:Context):Boolean {
        val ops=c.getSystemService(AppOpsManager::class.java)
        @Suppress("DEPRECATION")
        return ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS,Process.myUid(),c.packageName)==AppOpsManager.MODE_ALLOWED
    }
    fun set(c:Context,kind:String,value:Boolean){
        require(kind in names)
        attach(c)
        require(!value || kind!="apps" || usageAllowed(c))
        Archive.prefs(c).edit().putBoolean("mod_$kind",value).apply()
        if(kind=="apps")lastUsage=System.currentTimeMillis()
        if(kind=="network"){lastBytes=-1;lastTransport=""}
        if(kind=="device")lastBattery=""
        configure()
        if(value)log(kind,"Kayıt açıldı")
    }
    private fun configure(){
        epoch++
        main.removeCallbacks(tick)
        if(registered){app.unregisterReceiver(receiver);registered=false}
        if(enabled(app,"device")){
            val filter=IntentFilter().apply{
                addAction(Intent.ACTION_SCREEN_ON);addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_POWER_CONNECTED);addAction(Intent.ACTION_POWER_DISCONNECTED)
                addAction(Intent.ACTION_BATTERY_CHANGED)
            }
            val initial=if(Build.VERSION.SDK_INT>=33)app.registerReceiver(receiver,filter,Context.RECEIVER_NOT_EXPORTED)
            else app.registerReceiver(receiver,filter)
            registered=true
            if(initial?.action==Intent.ACTION_BATTERY_CHANGED)receiver.onReceive(app,initial)
            if(lastBattery.isEmpty()){
                val percent=app.getSystemService(BatteryManager::class.java).getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
                if(percent in 0..100){
                    lastBattery="Pil %$percent"
                    log("device",lastBattery)
                }
            }
        }
        if(enabled(app,"apps")||enabled(app,"network"))main.post(tick)
    }
    private val receiver=object:BroadcastReceiver(){
        override fun onReceive(c:Context,intent:Intent){
            val text=when(intent.action){
                Intent.ACTION_POWER_CONNECTED->"Şarja bağlandı"
                Intent.ACTION_POWER_DISCONNECTED->"Şarj bağlantısı kesildi"
                Intent.ACTION_SCREEN_ON->"Ekran açıldı"
                Intent.ACTION_SCREEN_OFF->"Ekran kapandı"
                Intent.ACTION_BATTERY_CHANGED->{
                    val level=intent.getIntExtra(BatteryManager.EXTRA_LEVEL,-1)
                    val scale=intent.getIntExtra(BatteryManager.EXTRA_SCALE,100)
                    if(level<0||scale<=0)return
                    val state="Pil %${level*100/scale}"
                    if(lastBattery==state)return
                    lastBattery=state
                    state
                }
                else->return
            }
            log("device",text)
        }
    }
    private val tick=object:Runnable{
        override fun run(){
            val now=System.currentTimeMillis()
            if(enabled(app,"network")){
                val manager=app.getSystemService(ConnectivityManager::class.java)
                val caps=runCatching{manager.getNetworkCapabilities(manager.activeNetwork)}.getOrNull()
                val name=when {
                    caps==null->"Çevrimdışı"
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)->"VPN"
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)->"Wi-Fi"
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)->"Mobil"
                    else->"Diğer ağ"
                }
                val bytes=TrafficStats.getTotalRxBytes()+TrafficStats.getTotalTxBytes()
                val delta=if(lastBytes<0||bytes<lastBytes)0 else bytes-lastBytes
                if(lastTransport!=name || delta>0)log("network","$name · Cihaz toplamı +$delta bayt")
                lastTransport=name;lastBytes=bytes
            }
            if(enabled(app,"apps")){
                if(!usageAllowed(app)){
                    set(app,"apps",false)
                    Archive.signal()
                    return
                }
                val start=lastUsage
                val generation=epoch
                lastUsage=now
                if(start in 1 until now)worker.execute{
                    runCatching {
                        val events=app.getSystemService(UsageStatsManager::class.java).queryEvents(start,now)
                        val e=UsageEvents.Event()
                        while(events.hasNextEvent()){
                            events.getNextEvent(e)
                            val action=when(e.eventType){
                                1->"Öne geldi"
                                2->"Arka plana geçti"
                                else->continue
                            }
                            val time=e.timeStamp
                            val text="$action · ${e.packageName}"
                            main.post { if(epoch==generation)log("apps",text,time) }
                        }
                    }
                }
            }
            main.postDelayed(this,30000)
        }
    }
    private fun log(kind:String,text:String,time:Long=System.currentTimeMillis()){
        if(!enabled(app,kind))return
        Archive.submit(app){if(enabled(app,kind))it.event(kind,text,time)}
    }
    fun diagnostic(c:Context,text:String) {
        attach(c)
        if(enabled(c,"system"))log("system",text)
    }
}

