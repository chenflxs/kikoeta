package com.kikoeta.transl.ipc;

interface IKikoetaTranslCallback {
    oneway void onJobUpdated(String jobId, String status, int cursor);
    oneway void onSessionRevoked(String reason);
}
