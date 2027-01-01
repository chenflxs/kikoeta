package com.kikoeta.transl.ipc;

import android.os.Bundle;
import com.kikoeta.transl.ipc.IKikoetaTranslCallback;

interface IKikoetaTranslControl {
    Bundle handshake(in Bundle clientInfo);
    Bundle refreshSession();
    void registerCallback(IKikoetaTranslCallback callback);
    void unregisterCallback(IKikoetaTranslCallback callback);
    void setKeepAliveHint(boolean active, String reason);
}
