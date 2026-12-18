package com.persistsoft.pingstow

import android.app.Notification
import android.content.*
import android.graphics.Bitmap
import android.os.*
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

internal object Archive {
    private val writes=Executors.newSingleThreadExecutor()
    private val reads=Executors.newSingleThreadExecutor()
    val main=Handler(Looper.getMainLooper())
    @Volatile var connected=false
    @Volatile var failed=false
    @Volatile var notifyUi:(()->Unit)?=null
    private var db:History?=null
    fun prefs(c:Context)=c.getSharedPreferences("archive",Context.MODE_PRIVATE)
    fun active(c:Context)=prefs(c).getBoolean("enabled",false)
    fun signal(){main.post { notifyUi?.invoke() }}
    @Synchronized private fun store(c:Context)=db?:History(c).also{db=it}
    fun submit(c:Context, onFailure:(()->Unit)?=null, read:Boolean=false, action:(History)->Unit) {
        val app=c.applicationContext
        (if(read)reads else writes).execute {
            try {
                val history=store(app)
                history.writableDatabase
                action(history)
            } catch (_:Exception) {
                if(onFailure!=null)main.post{onFailure()}
                else if(!failed){failed=true;signal()}
            }
        }
    }
    fun enable(c:Context,value:Boolean){
        prefs(c).edit().putBoolean("enabled",value).apply()
        if(!value)submit(c){it.closeMissing(emptySet())}
        RecordingService.sync(c)
        signal()
    }
    private var checked=0L
    fun maintain(c:Context){
        val now=System.currentTimeMillis()
        if(now-checked in 0..3600000L)return
        checked=now
        val days=prefs(c).getLong("days",0L)
        if(days>0)submit(c){it.prune(days)}
    }
}

internal data class Capture(
    val systemKey:String,val pkg:String,val title:String,val body:String,
    val posted:Long,val time:Long,val observed:Boolean=false,val bitmap:Bitmap?=null
) {
    fun image():ByteArray? {
        val b=bitmap?:return null
        if(b.isRecycled || b.width.toLong()*b.height>16000000L)return null
        return runCatching{
            val scale=minOf(1.0,720.0/maxOf(b.width,b.height))
            val thumb=Bitmap.createScaledBitmap(b,maxOf(1,(b.width*scale).toInt()),maxOf(1,(b.height*scale).toInt()),true)
            ByteArrayOutputStream().use{out->
                if(thumb.compress(Bitmap.CompressFormat.JPEG,78,out) && out.size()<=524288)out.toByteArray() else null
            }
        }.getOrNull()
    }
}

class Listener : NotificationListenerService() {
    override fun onListenerConnected(){
        Archive.connected=true
        RecordingService.sync(this)
        Modules.attach(applicationContext)
        Modules.diagnostic(this,"Bildirim erişimi bağlandı")
        Archive.maintain(this)
        if(Archive.active(this)){
            val snapshot=runCatching{activeNotifications}.getOrNull()
            if(snapshot!=null){
                val live=snapshot.mapTo(hashSetOf()){hash(it.key)}
                Archive.submit(this){it.closeMissing(live)}
                for(item in snapshot)capture(item,true)
            }
        }
        Archive.signal()
    }
    private fun detached(){
        if(!Archive.connected)return
        Archive.connected=false
        RecordingService.sync(this)
        Modules.diagnostic(this,"Bildirim bağlantısı kesildi")
        Archive.signal()
    }
    override fun onListenerDisconnected(){
        detached()
        if(Archive.active(this))runCatching { requestRebind(ComponentName(this,Listener::class.java)) }
    }
    override fun onDestroy(){detached();super.onDestroy()}
    override fun onNotificationPosted(sbn:StatusBarNotification)=capture(sbn,false)
    @Suppress("DEPRECATION")
    private fun capture(sbn:StatusBarNotification,observed:Boolean){
        if(!Archive.active(this)||sbn.packageName==packageName)return
        val now=System.currentTimeMillis()
        try {
            val extras=sbn.notification.extras?:Bundle.EMPTY
            fun text(key:String)=runCatching{extras.getCharSequence(key)?.toString()}.getOrNull()
            val title=text(Notification.EXTRA_TITLE).orEmpty()
            val lines=runCatching{extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)?.joinToString("\n")}.getOrNull()
            val chat=runCatching{
                extras.getParcelableArray(Notification.EXTRA_MESSAGES)?.takeLast(50)?.mapNotNull {
                    val msg=it as? Bundle ?:return@mapNotNull null
                    val content=msg.getCharSequence("text")?:return@mapNotNull null
                    val person=msg.getCharSequence("sender")
                    if(person.isNullOrBlank())content.toString() else "$person · $content"
                }?.joinToString("\n")
            }.getOrNull()
            val body=listOf(chat,text(Notification.EXTRA_BIG_TEXT),lines,text(Notification.EXTRA_TEXT),
                sbn.notification.tickerText?.toString()).firstOrNull{!it.isNullOrBlank()}.orEmpty()
            val picture=if(Archive.prefs(this).getBoolean("pictures",false))
                runCatching{extras.getParcelable<Bitmap>(Notification.EXTRA_PICTURE)}.getOrNull() else null
            val data=Capture(sbn.key,sbn.packageName,title.take(1024),body.take(32768),sbn.postTime,now,observed,picture)
            Archive.maintain(this)
            Archive.submit(this){ h->
                if(Archive.active(this) && h.record(data))Archive.signal()
            }
        }catch(_:RuntimeException){Archive.failed=true;Archive.signal()}
    }
    override fun onNotificationRemoved(sbn:StatusBarNotification){
        if(!Archive.active(this)||sbn.packageName==packageName)return
        val now=System.currentTimeMillis()
        val key=sbn.key
        Archive.submit(this){if(it.closeEntry(key,now))Archive.signal()}
    }
}
