# MetroCompanion

An iPhone app for riding the Delhi Metro without counting stops in your head.

Pick where you're getting on and where you're going. The app works out the route, then keeps your next stop on the Lock Screen and in the Dynamic Island, so you can put your phone away and still know where you are.

You can tell it when you reach a station, or turn on location and let it work that out. GPS is hopeless underground, so when it isn't sure, it doesn't guess. It can also nudge you before you need to change lines or get off.

## Before you trust it with your commute

- It doesn't know where the trains actually are. Times come from a timetable stored in the app, which also means route planning works offline.
- That timetable ran out at the end of 2025. Treat the times as a rough guide until it's updated.
- This isn't an official DMRC app.

## Running it

Open `MetroCompanion.xcodeproj` in Xcode, pick your own signing team, and hit Run. It needs iOS 27, so you'll need a version of Xcode that supports that.

If something's off, like a wrong station or a silly route, open an issue and tell me which trip you were trying to make.
