import QtQuick 2.0
import Biometryd 0.0

Item {
    id: root
    width: 1; height: 1

    Component.onCompleted: {
        console.log("available:", Biometryd.available)
        var user = Qt.createQmlObject('import Biometryd 0.0; User { uid: 32011 }', root)
        var op = Biometryd.defaultDevice.templateStore.enroll(user)
        var obs = Qt.createQmlObject('import Biometryd 0.0; Observer {}', root)
        obs.progressed.connect(function(percent, details) {
            console.log("BIO_ENROLL_PROGRESS:", percent)
        })
        obs.succeeded.connect(function(result) {
            console.log("BIO_ENROLL_OK:", JSON.stringify(result))
            Qt.quit()
        })
        obs.failed.connect(function(reason) {
            console.log("BIO_ENROLL_FAIL:", reason)
            Qt.quit()
        })
        if (!op.start(obs)) {
            console.log("BIO_ENROLL_START_FAIL")
            Qt.quit()
        }
        timeout.start()
    }

    Timer {
        id: timeout
        interval: 120000
        repeat: false
        onTriggered: { console.log("BIO_ENROLL_TIMEOUT"); Qt.quit() }
    }
}
