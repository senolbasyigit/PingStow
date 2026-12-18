package com.persistsoft.pingstow

import android.app.*
import android.content.*
import android.os.Build
import android.provider.Settings
import android.view.WindowManager
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity:FlutterFragmentActivity(){
    private var unlocked=false
    private var prompt:BiometricPrompt?=null
    private var pending:TransferRequest?=null
    private val prefs get()=Archive.prefs(this)
    private val locked get()=prefs.getBoolean("lock",false)&&!unlocked
    private data class TransferRequest(val mode:String,val password:String,val kind:String,val result:MethodChannel.Result)
    override fun onResume(){
        super.onResume()
        RecordingService.visible=true
        RecordingService.sync(this)
        Modules.attach(applicationContext)
        Archive.maintain(this)
        Archive.signal()
    }
    override fun onPause(){
        RecordingService.visible=false
        if(prompt==null)unlocked=false
        Archive.signal()
        super.onPause()
    }
    override fun onStop(){
        unlocked=false
        super.onStop()
    }
    private fun authorize(result:MethodChannel.Result,set:Boolean?=null){
        if(prompt!=null){result.error("busy","Doğrulama sürüyor",null);return}
        val flags=BiometricManager.Authenticators.BIOMETRIC_WEAK or BiometricManager.Authenticators.DEVICE_CREDENTIAL
        if(BiometricManager.from(this).canAuthenticate(flags)!=BiometricManager.BIOMETRIC_SUCCESS){
            result.error("lock","Önce Android ekran kilidini etkinleştir.",null);return
        }
        val p=BiometricPrompt(this,object:BiometricPrompt.AuthenticationCallback(){
            override fun onAuthenticationSucceeded(value:BiometricPrompt.AuthenticationResult){
                prompt=null;unlocked=true
                if(set!=null)prefs.edit().putBoolean("lock",set).apply()
                result.success(true)
                Archive.signal()
            }
            override fun onAuthenticationError(code:Int,message:CharSequence){
                prompt=null;result.success(false)
            }
        })
        prompt=p
        p.authenticate(BiometricPrompt.PromptInfo.Builder().setTitle("PingStow arşivi").setAllowedAuthenticators(flags).build())
    }
    private fun hasAccess():Boolean{
        val component=ComponentName(this,Listener::class.java)
        return if(Build.VERSION.SDK_INT>=27)getSystemService(NotificationManager::class.java).isNotificationListenerAccessGranted(component)
        else Settings.Secure.getString(contentResolver,"enabled_notification_listeners")?.split(':')?.any{ComponentName.unflattenFromString(it)==component}==true
    }
    private fun status():Data{
        if(locked)return mapOf("locked" to true)
        return mapOf("locked" to false,"lock" to prefs.getBoolean("lock",false),"enabled" to Archive.active(this),
            "access" to hasAccess(),"connected" to Archive.connected,"failed" to Archive.failed,"usage" to Modules.usageAllowed(this),
            "tecno" to Build.BRAND.equals("TECNO",true),"foreground" to RecordingService.preferred(this),
            "running" to RecordingService.running,"canNotify" to getSystemService(NotificationManager::class.java).areNotificationsEnabled(),
            "days" to prefs.getLong("days",0),"pictures" to prefs.getBoolean("pictures",false),"transfer" to (Build.VERSION.SDK_INT>=26),
            "modules" to Modules.names.filter{Modules.enabled(this,it)})
    }
    private fun picker(args:Data,result:MethodChannel.Result){
        check(pending==null)
        val mode=args.str("mode")
        val save=mode=="backup"
        val intent=Intent(if(save)Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT).apply{
            addCategory(Intent.CATEGORY_OPENABLE)
            type=if(save)"application/octet-stream" else "*/*"
            if(save)putExtra(Intent.EXTRA_TITLE,"PingStow-${System.currentTimeMillis()}.pst")
        }
        pending=TransferRequest(mode,args.str("password"),args.str("kind"),result)
        try {startActivityForResult(intent,530)} catch(e:Exception){pending=null;throw e}
    }
    @Deprecated("Used by Flutter activity")
    override fun onActivityResult(requestCode:Int,resultCode:Int,data:Intent?){
        super.onActivityResult(requestCode,resultCode,data)
        if(requestCode!=530)return
        val req=pending?:return
        pending=null
        val uri=data?.data
        if(resultCode!=RESULT_OK||uri==null){req.result.success(null);return}
        Archive.submit(this, {req.result.error("file","Dosya işlenemedi. Parola, dosya biçimi ve boyutu kontrol et.",null)},req.mode=="backup"){
            val count=Transfer(it).run(uri,req.mode,req.password,req.kind)
            if(req.mode=="restore")it.prune(prefs.getLong("days",0))
            Archive.main.post{req.result.success(count);Archive.signal()}
        }
    }
    override fun configureFlutterEngine(engine:FlutterEngine){
        super.configureFlutterEngine(engine)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        val channel=MethodChannel(engine.dartExecutor.binaryMessenger,"pingstow/archive")
        Archive.notifyUi={channel.invokeMethod("changed",null)}
        channel.setMethodCallHandler{call,result->
            @Suppress("UNCHECKED_CAST")
            val args=call.arguments as? Data?:emptyMap()
            val method=call.method
            val value=args["value"]==true
            fun ok(){result.success(null)}
            fun launch(intent:Intent){startActivity(intent);ok()}
            try {
                when{
                    method=="status"->result.success(status())
                    method=="unlock"->authorize(result)
                    locked->result.error("locked","Arşiv kilitli",null)
                    else->when(method){
                        "lock"->authorize(result,value)
                        "access"->launch(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                        "usage"->launch(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
                        "powerSettings"->launch(Intent("com.transsion.batterylab.app_saving").setPackage("com.transsion.batterylab"))
                        "notifications"->{
                            if(Build.VERSION.SDK_INT>=33 && !prefs.getBoolean("asked",false)){
                                prefs.edit().putBoolean("asked",true).apply()
                                requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS),42);ok()
                            }else launch(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,android.net.Uri.parse("package:$packageName")))
                        }
                        "enable"->{Archive.enable(this,value);ok()}
                        "foreground","pictures"->{
                            prefs.edit().putBoolean(method,value).apply()
                            if(method=="foreground")RecordingService.sync(this)
                            ok()
                        }
                        "module"->{Modules.set(this,args.str("kind"),value);ok()}
                        "icon"->{
                            val pkg=call.arguments as? String
                            val data=runCatching{
                                val icon=packageManager.getApplicationIcon(requireNotNull(pkg))
                                val bitmap=android.graphics.Bitmap.createBitmap(96,96,android.graphics.Bitmap.Config.ARGB_8888)
                                icon.setBounds(0,0,96,96)
                                icon.draw(android.graphics.Canvas(bitmap))
                                java.io.ByteArrayOutputStream().use{stream->
                                    bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG,100,stream)
                                    stream.toByteArray()
                                }
                            }.getOrNull()
                            result.success(data)
                        }
                        "file"->picker(args,result)
                        "page","picture","sources","policy","favorite","delete","estimate","days","events"->{
                            val read=method in listOf("page","picture","sources","estimate","events")
                            Archive.submit(this,{result.error("db","Arşiv işlemi başarısız. Depolama alanını kontrol et.",null)},read){h->
                                val out:Any?=when(method){
                                    "page"->h.page(args)
                                    "events"->h.events(args.str("kind"),args.num("before",Long.MAX_VALUE))
                                    "picture"->h.picture(args.num("id"))
                                    "sources"->h.sources()
                                    "policy"->{h.setPolicy(args.str("source"),args.str("flag"),value);null}
                                    "favorite"->{h.writableDatabase.change("UPDATE records SET favorite=? WHERE id=?",if(value)1 else 0,args.num("id"));null}
                                    "delete"->{h.delete(args);null}
                                    "estimate"->h.estimate(args.num("days"))
                                    "days"->{
                                        val days=args.num("days")
                                        require(days in listOf(0L,7L,30L,90L))
                                        h.prune(days);prefs.edit().putLong("days",days).apply();null
                                    }
                                    else->null
                                }
                                Archive.main.post{if(locked)result.error("locked","Arşiv kilitli",null) else result.success(out)}
                            }
                        }
                        else->result.notImplemented()
                    }
                }
            }catch(_:Exception){result.error("action","İşlem başlatılamadı. İzinleri ve ayarları kontrol et.",null)}
        }
    }
    override fun cleanUpFlutterEngine(engine:FlutterEngine){
        Archive.notifyUi=null
        super.cleanUpFlutterEngine(engine)
    }
}

