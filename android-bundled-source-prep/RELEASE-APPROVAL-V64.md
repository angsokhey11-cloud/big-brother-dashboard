# V64 Android development update approval

Owner: Sokkhey Ang
Date: 22-Dec-2026
Scope: Matching exchange rate and Copy rate for full cross-currency bank invoices.

The owner explicitly requested publication to the existing bundled Android update channel, and reported that the V3.0.64 candidate passed the normal security check on his device. This is a user-reported Play Protect assessment, not universal clearance.

- Candidate: BIG-BROTHER-v3.0.64-review.apk (versionCode 30064).
- Package: com.bigbrother.online.bundleddev.
- Signed assessment run: 51087615870; artifact 17559915626.
- Source: 8f11e0aefff36606d40b090f09c4003bef1a434e.
- Signed APK SHA-256: 4683e6c32fcb8aee211f6b5a7b4ace6c8f1cef7d99a85bf83230804afcd06c13.
- V63 baseline verification, scoped payload delta, matching-rate panel and loader regression, certificate and APK alignment passed in the assessment.
- Publish only the exact signed, verified artifact (no rebuild or re-sign), retain the original V63 APK, and advance only the existing bundled-online-dev manifest after verifying the uploaded APK.
- The V63 native/security baseline remains immutable and the read-only update notification model is unchanged.
