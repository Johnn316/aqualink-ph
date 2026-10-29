/// Account-scoped browser key for the customer first-open welcome dialog.
///
/// A global key lets one signed-in customer suppress the dialog for every
/// other account that later uses the same browser.
String welcomeStorageKey(String uid) => 'aqualink_welcome_seen_$uid';
