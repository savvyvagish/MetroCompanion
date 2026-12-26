# MetroCompanion

An iPhone app for riding the Delhi Metro without counting stops in your head.

Pick where you're getting on and where you're going. The app works out the route, then keeps your next stop on the Lock Screen and in the Dynamic Island, so you can put your phone away and still know where you are.

You can tell it when you reach a station, or turn on location and let it work that out. GPS is hopeless underground, so when it isn't sure, it doesn't guess. It can also nudge you before you need to change lines or get off.

Choosing a trip looks like this:

<img src="docs/screenshots/route.jpg" width="300" alt="Route from Knowledge Park to Noida Sec-18: about 53 minutes, 21 stops, 1 change, using the Aqua and Blue lines">

Once you're moving, the Dynamic Island takes over. Most of the time it's just a little train and the number of stops left:

<img src="docs/screenshots/island-compact.jpg" width="400" alt="Dynamic Island showing a train icon and 21 stops left">

Press and hold for the rest. Here it's telling me to walk to Noida Sec-52 and get on the Blue Line:

<img src="docs/screenshots/island-expanded.jpg" width="400" alt="Expanded Dynamic Island showing a walk to Noida Sec-52 for the Blue Line, with about 53 minutes left">

## Before you trust it with your commute

- It doesn't know where the trains actually are. Times come from a timetable stored in the app, which also means route planning works offline.
- That timetable ran out at the end of 2025. Treat the times as a rough guide until it's updated.
- This isn't an official DMRC app.

## Running it

Open `MetroCompanion.xcodeproj` in Xcode, pick your own signing team, and hit Run. It needs iOS 27, so you'll need a version of Xcode that supports that.

If something's off, like a wrong station or a silly route, open an issue and tell me which trip you were trying to make.
