package dev.codexbridge.wireguard_bridge

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Handler
import android.os.Looper
import com.wireguard.android.backend.GoBackend
import com.wireguard.android.backend.Tunnel
import com.wireguard.config.Config
import com.wireguard.crypto.Key
import com.wireguard.crypto.KeyPair
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.ByteArrayInputStream
import java.nio.charset.StandardCharsets
import java.util.concurrent.Executors

class WireGuardBridgePlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware,
    PluginRegistry.ActivityResultListener {
    private lateinit var channel: MethodChannel
    private lateinit var applicationContext: Context
    private var activity: Activity? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var pendingPermission: PendingPermission? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        applicationContext = binding.applicationContext
        TunnelManager.initialize(applicationContext)
        channel = MethodChannel(binding.binaryMessenger, CHANNEL_NAME)
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        failPendingPermission("L’activité Android a été fermée avant l’autorisation VPN.")
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "generateKeyPair" -> generateKeyPair(result)
            "derivePublicKey" -> derivePublicKey(call, result)
            "up" -> requestUp(call, result)
            "down" -> TunnelManager.down(result)
            "status" -> result.success(TunnelManager.isUp())
            else -> result.notImplemented()
        }
    }

    private fun generateKeyPair(result: MethodChannel.Result) {
        try {
            val pair = KeyPair()
            result.success(
                mapOf(
                    "privateKey" to pair.privateKey.toBase64(),
                    "publicKey" to pair.publicKey.toBase64(),
                ),
            )
        } catch (error: Exception) {
            result.error("key_generation_failed", error.message, null)
        }
    }

    private fun derivePublicKey(call: MethodCall, result: MethodChannel.Result) {
        try {
            val privateKey = requireArgument(call, "privateKey")
            result.success(KeyPair(Key.fromBase64(privateKey)).publicKey.toBase64())
        } catch (error: Exception) {
            result.error("invalid_private_key", "La clé privée WireGuard est invalide.", null)
        }
    }

    private fun requestUp(call: MethodCall, result: MethodChannel.Result) {
        val config = try {
            buildRestrictedConfig(
                privateKey = requireArgument(call, "privateKey"),
                peerPublicKey = requireArgument(call, "peerPublicKey"),
                endpoint = requireArgument(call, "endpoint"),
                address = restrictedPhoneAddress(requireArgument(call, "address")),
            )
        } catch (error: Exception) {
            result.error("invalid_config", error.message ?: "Configuration WireGuard invalide.", null)
            return
        }

        val permissionIntent = VpnService.prepare(applicationContext)
        if (permissionIntent == null) {
            TunnelManager.up(config, result)
            return
        }
        val currentActivity = activity
        if (currentActivity == null) {
            result.error(
                "vpn_permission_required",
                "Ouvrez Codex Bridge pour autoriser le tunnel VPN.",
                null,
            )
            return
        }
        if (pendingPermission != null) {
            result.error("vpn_permission_pending", "Une autorisation VPN est déjà en attente.", null)
            return
        }
        pendingPermission = PendingPermission(config, result)
        currentActivity.startActivityForResult(permissionIntent, VPN_PERMISSION_REQUEST)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != VPN_PERMISSION_REQUEST) return false
        val pending = pendingPermission ?: return true
        pendingPermission = null
        if (resultCode == Activity.RESULT_OK) {
            TunnelManager.up(pending.config, pending.result)
        } else {
            pending.result.error("vpn_permission_denied", "L’autorisation VPN a été refusée.", null)
        }
        return true
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
        binding.addActivityResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        detachFromActivity()
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivity() {
        detachFromActivity()
        failPendingPermission("L’activité Android a été fermée avant l’autorisation VPN.")
    }

    private fun detachFromActivity() {
        activityBinding?.removeActivityResultListener(this)
        activityBinding = null
        activity = null
    }

    private fun failPendingPermission(message: String) {
        pendingPermission?.result?.error("vpn_permission_cancelled", message, null)
        pendingPermission = null
    }

    private fun requireArgument(call: MethodCall, name: String): String {
        return call.argument<String>(name)?.trim()?.takeIf { it.isNotEmpty() }
            ?: throw IllegalArgumentException("Le champ $name est requis.")
    }

    private fun buildRestrictedConfig(
        privateKey: String,
        peerPublicKey: String,
        endpoint: String,
        address: String,
    ): Config {
        val text = """
            [Interface]
            PrivateKey = $privateKey
            Address = $address
            IncludedApplications = ${applicationContext.packageName}

            [Peer]
            PublicKey = $peerPublicKey
            Endpoint = $endpoint
            AllowedIPs = 10.14.0.1/32
            PersistentKeepalive = 25
        """.trimIndent()
        return Config.parse(
            ByteArrayInputStream(text.toByteArray(StandardCharsets.UTF_8)),
        )
    }

    private fun restrictedPhoneAddress(value: String): String {
        val match = PHONE_ADDRESS.matchEntire(value)
            ?: throw IllegalArgumentException(
                "Utilisez une adresse comprise entre 10.14.0.2/32 et 10.14.0.254/32.",
            )
        val host = match.groupValues[1].toInt()
        if (host !in 2..254) {
            throw IllegalArgumentException(
                "Utilisez une adresse comprise entre 10.14.0.2/32 et 10.14.0.254/32.",
            )
        }
        return value
    }

    private data class PendingPermission(
        val config: Config,
        val result: MethodChannel.Result,
    )

    companion object {
        private const val CHANNEL_NAME = "dev.codexbridge/wireguard"
        private const val VPN_PERMISSION_REQUEST = 7419
        private val PHONE_ADDRESS = Regex("""10\.14\.0\.(\d{1,3})/32""")
    }
}

private object TunnelManager {
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private lateinit var backend: GoBackend
    private var currentConfig: Config? = null

    private val tunnel = object : Tunnel {
        override fun getName() = "codex-bridge"

        override fun onStateChange(newState: Tunnel.State) = Unit
    }

    @Synchronized
    fun initialize(context: Context) {
        if (!::backend.isInitialized) backend = GoBackend(context.applicationContext)
    }

    fun isUp(): Boolean = try {
        backend.getState(tunnel) == Tunnel.State.UP
    } catch (_: Exception) {
        false
    }

    fun up(config: Config, result: MethodChannel.Result) {
        executor.execute {
            try {
                if (!isUp() || currentConfig != config) {
                    backend.setState(tunnel, Tunnel.State.UP, config)
                    currentConfig = config
                }
                mainHandler.post { result.success(null) }
            } catch (error: Exception) {
                mainHandler.post {
                    result.error(
                        "tunnel_start_failed",
                        error.message ?: "Le tunnel WireGuard n’a pas pu démarrer.",
                        null,
                    )
                }
            }
        }
    }

    fun down(result: MethodChannel.Result) {
        executor.execute {
            try {
                if (isUp()) backend.setState(tunnel, Tunnel.State.DOWN, null)
                currentConfig = null
                mainHandler.post { result.success(null) }
            } catch (error: Exception) {
                mainHandler.post {
                    result.error(
                        "tunnel_stop_failed",
                        error.message ?: "Le tunnel WireGuard n’a pas pu s’arrêter.",
                        null,
                    )
                }
            }
        }
    }
}
