// Real rejections and what settled them, by guideline. "*" holds the ones found by Apple's wording alone. Add a row after every new one.
let fixTable = #"""
{
  "2.1": [
    {
      "words": [
        "bypass the keychain"
      ],
      "fix": "Store keychain items in the data protection keychain: add kSecUseDataProtectionKeychain: true to every SecItem query. On the Mac the default login keychain asks for a password, and App Review stops there. (Machaon 2.3.5, 2026-10-25)",
      "reply": "The Mac app now stores its keychain items in the data protection keychain, so it no longer asks for a password at launch. This is in build [build number]."
    },
    {
      "words": [
        "information needed"
      ],
      "fix": "Apple asked for information, not a code change. The answers are written in app/store/review-notes.txt. Item 1 is a screen recording from a real iPhone on the latest iOS that starts with launching the app. Only the owner can make it, so say it is attached only once it is. Items 2 to 7 are already written there. (Trippy iPhone 2.2.3, 2026-12-22)"
    }
  ],
  "5.1.1(ix)": [
    {
      "words": [],
      "fix": "Apple wants an organization developer account. If the submission carries bug fixes, reply and ask for approval now under Apple's bug-fix provision, then plan the account before the next update. (Talli 4.0.0, 2026-10-25)",
      "reply": "This update only contains bug fixes. Could you approve it under the bug-fix provision? We will move the app to an organization account before the next feature update."
    }
  ],
  "*": [
    {
      "words": [
        "sign in with apple",
        "error"
      ],
      "fix": "Check the Mac target's entitlements for com.apple.developer.applesignin. An iOS-only entitlement makes the Mac sign-in fail with an error. (Melete 3.1, 2026-10-25)",
      "reply": "Sign in with Apple now works on the Mac: the Mac target carries the Sign in with Apple entitlement. This is in build [build number]."
    },
    {
      "words": [
        "lsapplicationcategorytype"
      ],
      "fix": "Add LSApplicationCategoryType to the Mac target's Info.plist properties in project.yml.",
      "reply": "The Mac build now declares its App Store category in Info.plist (LSApplicationCategoryType). This is in build [build number]."
    },
    {
      "words": [
        "cut off"
      ],
      "fix": "Find the sheet or view whose content is taller than a 13-inch screen and put it in a ScrollView or give it a maximum height. Check the screenshots Apple attached.",
      "reply": "The screen Apple flagged now scrolls, so no content is cut off on a 13-inch display. This is in build [build number]."
    }
  ],
  "5.1.1": [
    {
      "words": [
        "purpose string"
      ],
      "fix": "Say in the usage description what the app does with the data and give one example, in every language: \"For example, a 5-minute session adds 5 Mindful Minutes to today.\" (Airwell 1.6, 2026-12-22)",
      "reply": "The purpose string now says how the app uses this data and gives an example. This is in build [build number]."
    }
  ]
}
"""#
