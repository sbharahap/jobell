import AppIntents

/// Declares the framework as a source of App Intents.
///
/// Intents compiled into a framework are not discovered by themselves: the app and the extension
/// each have to name the package, and the system then indexes what it vends. Without this the
/// metadata sits in the framework unread.
public struct JobellAppIntents: AppIntentsPackage {}
