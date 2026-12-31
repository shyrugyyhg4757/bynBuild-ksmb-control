p = 'android/app/src/main/AndroidManifest.xml'
s = open(p).read()
if 'android.permission.INTERNET' not in s:
    s = s.replace('<application', '<uses-permission android:name="android.permission.INTERNET"/>\n    <application', 1)
s = s.replace('android:label="ksmb_control"', 'android:label="KSMB" android:allowBackup="false"')
open(p, 'w').write(s)
