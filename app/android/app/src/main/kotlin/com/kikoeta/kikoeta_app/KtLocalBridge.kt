package com.kikoeta.kikoeta_app

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import com.kikoeta.transl.ipc.IKikoetaTranslControl
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CompletableFuture
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Process-owned Binder client bridge for connecting to the local
 * `kikoeta.chenflxs.transl` Android app over `IKikoetaTranslControl`.
 */
object KtLocalBridge {
    const val CHANNEL = "kikoeta/kt_local"
    private const val KT_PACKAGE = "kikoeta.chenflxs.transl"
    private const val KT_ACTION = "kikoeta.chenflxs.transl.action.LOCAL_CONTROL"
    private const val PROTOCOL_VERSION = 1
    private const val BIND_TIMEOUT_SECONDS = 12L

    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()
    private val stateLock = Any()

    private lateinit var appContext: Context
    private var channel: MethodChannel? = null

    private var control: IKikoetaTranslControl? = null
    private var bound = false
    private var deathRecipient: IBinder.DeathRecipient? = null
    private var bindFuture: CompletableFuture<IKikoetaTranslControl>? = null

    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
            val stub = IKikoetaTranslControl.Stub.asInterface(service)
            val recipient = IBinder.DeathRecipient {
                handleDisconnected()
            }
            try {
                service?.linkToDeath(recipient, 0)
            } catch (_: Exception) {}
            val future: CompletableFuture<IKikoetaTranslControl>?
            synchronized(stateLock) {
                control = stub
                deathRecipient = recipient
                future = bindFuture
                bindFuture = null
            }
            if (stub != null) {
                future?.complete(stub)
            } else {
                future?.completeExceptionally(
                    IllegalStateException("Local control binder is null"),
                )
            }
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            handleDisconnected()
        }

        override fun onBindingDied(name: ComponentName?) {
            handleDisconnected()
        }
    }

    fun register(context: Context, flutterEngine: FlutterEngine) {
        appContext = context.applicationContext
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "isInstalled" -> result.success(isServiceInstalled())
                "connect" -> {
                    executor.execute {
                        try {
                            val response = connectAndHandshake()
                            mainHandler.post { result.success(response) }
                        } catch (t: Throwable) {
                            mainHandler.post {
                                result.error(
                                    "KT_CONNECT_FAILED",
                                    t.message ?: t.javaClass.simpleName,
                                    null,
                                )
                            }
                        }
                    }
                }
                "setKeepAlive" -> {
                    val active = call.argument<Boolean>("active") ?: false
                    val reason = call.argument<String>("reason") ?: "dictation"
                    executor.execute {
                        try {
                            val stub = synchronized(stateLock) { control }
                            stub?.setKeepAliveHint(active, reason)
                            mainHandler.post { result.success(null) }
                        } catch (t: Throwable) {
                            mainHandler.post {
                                result.error(
                                    "KT_KEEPALIVE_FAILED",
                                    t.message ?: t.javaClass.simpleName,
                                    null,
                                )
                            }
                        }
                    }
                }
                "disconnect" -> {
                    executor.execute {
                        unbindInternal()
                        mainHandler.post { result.success(null) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun serviceIntent(): Intent =
        Intent(KT_ACTION).setPackage(KT_PACKAGE)

    private fun isServiceInstalled(): Boolean {
        return try {
            val pm = appContext.packageManager
            val resolved = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.resolveService(
                    serviceIntent(),
                    PackageManager.ResolveInfoFlags.of(0),
                )
            } else {
                @Suppress("DEPRECATION")
                pm.resolveService(serviceIntent(), 0)
            }
            resolved != null
        } catch (_: Exception) {
            false
        }
    }

    private fun connectAndHandshake(): Map<String, Any?> {
        if (!isServiceInstalled()) {
            return mapOf(
                "status" to "not_installed",
                "errorMessage" to "kikoeta-transl is not installed",
            )
        }
        val stub = ensureBound()
        val clientInfo = Bundle().apply {
            putInt("protocolVersion", PROTOCOL_VERSION)
            putString("clientPackage", appContext.packageName)
            putString("clientVersion", getClientVersion())
        }
        val bundle = try {
            stub.handshake(clientInfo)
        } catch (t: Throwable) {
            handleDisconnected()
            throw t
        }
        val status = bundle?.getString("status") ?: "engine_error"
        val caps = bundle?.getStringArrayList("capabilities") ?: arrayListOf()
        return mapOf(
            "status" to status,
            "protocolVersion" to (bundle?.getInt("protocolVersion", PROTOCOL_VERSION)
                ?: PROTOCOL_VERSION),
            "endpoint" to (bundle?.getString("endpoint") ?: ""),
            "authScheme" to (bundle?.getString("authScheme") ?: "basic"),
            "username" to (bundle?.getString("username") ?: "local"),
            "sessionToken" to (bundle?.getString("sessionToken") ?: ""),
            "capabilities" to ArrayList<String>(caps),
            "errorMessage" to bundle?.getString("errorMessage"),
        )
    }

    private fun ensureBound(): IKikoetaTranslControl {
        val future: CompletableFuture<IKikoetaTranslControl>
        var needBind = false
        synchronized(stateLock) {
            val existing = control
            if (existing != null && existing.asBinder().isBinderAlive) {
                return existing
            }
            val pending = bindFuture
            if (pending != null) {
                future = pending
            } else {
                future = CompletableFuture()
                bindFuture = future
                needBind = true
            }
        }
        if (needBind) {
            val ok = try {
                appContext.bindService(
                    serviceIntent(),
                    connection,
                    Context.BIND_AUTO_CREATE,
                )
            } catch (t: Throwable) {
                synchronized(stateLock) {
                    if (bindFuture === future) bindFuture = null
                }
                future.completeExceptionally(t)
                false
            }
            if (ok) {
                synchronized(stateLock) { bound = true }
            } else {
                synchronized(stateLock) {
                    if (bindFuture === future) bindFuture = null
                }
                future.completeExceptionally(
                    IllegalStateException("Failed to bind to kikoeta-transl service"),
                )
            }
        }
        return try {
            future.get(BIND_TIMEOUT_SECONDS, TimeUnit.SECONDS)
        } catch (t: Throwable) {
            synchronized(stateLock) {
                if (bindFuture === future) bindFuture = null
            }
            throw t
        }
    }

    private fun handleDisconnected() {
        val oldControl: IKikoetaTranslControl?
        val oldRecipient: IBinder.DeathRecipient?
        synchronized(stateLock) {
            oldControl = control
            oldRecipient = deathRecipient
            control = null
            deathRecipient = null
            bindFuture?.completeExceptionally(
                IllegalStateException("Service disconnected"),
            )
            bindFuture = null
        }
        if (oldControl != null && oldRecipient != null) {
            try {
                oldControl.asBinder().unlinkToDeath(oldRecipient, 0)
            } catch (_: Exception) {}
        }
        mainHandler.post {
            channel?.invokeMethod("onDisconnected", null)
        }
    }

    private fun unbindInternal() {
        val shouldUnbind: Boolean
        val oldControl: IKikoetaTranslControl?
        val oldRecipient: IBinder.DeathRecipient?
        synchronized(stateLock) {
            shouldUnbind = bound
            bound = false
            oldControl = control
            oldRecipient = deathRecipient
            control = null
            deathRecipient = null
            bindFuture?.completeExceptionally(
                IllegalStateException("Disconnected"),
            )
            bindFuture = null
        }
        if (oldControl != null && oldRecipient != null) {
            try {
                oldControl.asBinder().unlinkToDeath(oldRecipient, 0)
            } catch (_: Exception) {}
        }
        if (shouldUnbind) {
            try {
                appContext.unbindService(connection)
            } catch (_: Exception) {}
        }
    }

    private fun getClientVersion(): String {
        return try {
            val pm = appContext.packageManager
            val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageInfo(appContext.packageName, PackageManager.PackageInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(appContext.packageName, 0)
            }
            info.versionName ?: ""
        } catch (_: Exception) {
            ""
        }
    }
}
