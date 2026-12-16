# 🎁 Amigo Secreto · Secret Santa

A one-page Secret Santa app in Spanish and English. The organizer shares one link with the group, everyone joins with their name, and after **Sortear / Draw names** each person's own link shows them who they're gifting. Nobody needs an account or an app.

## How it works

1. **The organizer** taps **Create a new Secret Santa** and gets an **organizer link**. Copy it somewhere safe (your notes, a saved message): it's the only way back into the game from another phone or computer. The games you organize are also listed on the home page of the browser you created them in.
2. **The group link** goes in the group chat. Each person opens it, types their name, and receives their **personal link**. The organizer can also add people by name (pasting a whole list works), plus a budget, a date, a message, and a gift hint per person.
3. **Optional rules** keep couples or housemates from drawing each other.
4. **Draw names.** The draw runs on the server, so the organizer's screen never shows who got whom. Joining closes once names are drawn.
5. **Each participant** opens their personal link, taps the gift 🎁, and sees their person, their gift hint and wishlist, and the event details.

**Personal links are permanent.** One link per person works before the draw (to write a wishlist) and after it (to see who they're gifting). Redrawing, adding someone late or editing the details never means sending new links; the organizer's **🔗 Personal links** view can re-send anyone's link at any time and shows who has opened theirs. Redrawing or changing who plays after someone has looked asks first, and names who'd be affected.

## Wishlists

Everyone writes their wishlist on their personal link: gift ideas with optional links, changeable at any time. Whoever draws them sees the current list on their reveal, even if it changed after the draw.

## Reminders and calendar

On Android (in Chrome) and on computers, the personal link has a **Reminders** card. Nothing is asked until you tap **Turn on reminders**. You then get a notification when the person you're gifting changes their wishlist, a daily nudge to decorate the tree, a reminder to buy the present a week and two days before, and one the day before and the morning of the exchange. Each kind has its own switch, and lock-screen text never shows a name.

When the exchange has a date and time, the personal link also offers **Google Calendar** and **Other calendar (.ics)**, with alarms a day and two hours before. These work on every phone, iPhone included. A saved event is a copy, so it won't move if the organizer changes the date later.

## Setup

Games and wishlists are stored in a free [Supabase](https://supabase.com) project:

1. Create a Supabase project.
2. In its **SQL Editor**, run [`supabase/setup.sql`](supabase/setup.sql). It creates everything, and running it again is safe; do that after updating it.
3. From **Project Settings → API Keys**, copy the **Project URL** and the **publishable** key (or the legacy **anon** key) into `API_URL` and `API_KEY` near the top of the script in `index.html`. Both are meant to be public. Never use the secret / `service_role` key.

The tables are closed to the public; the page can only reach them through functions that each need the right link's key.

Reminders need three more things. Without them the rest of the app works, and only reminders stay silent:

1. In **Vault**, a secret named `push_secret` with a long random value.
2. An **Edge Function** named `push`, created in the dashboard editor from [`supabase/functions/push/index.ts`](supabase/functions/push/index.ts), with **Verify JWT** off and three secrets: `PUSH_SECRET` (the same value as the Vault secret), `VAPID_KEYS` (a P-256 key pair as `{ "publicKey": <JWK>, "privateKey": <JWK> }`) and `VAPID_CONTACT` (a `mailto:` address).
3. The matching public key, in raw base64url form, in `VAPID_PUBLIC` in `index.html`. Also change the function URL in `setup.sql` and the project URL and key in `index.ts` to your project's.

A free Supabase project pauses after a week or so with no traffic. **While it's paused, nobody can open a game or reveal their person**, so un-pause it from the dashboard before your gift exchange. Old-style links from before hosting still reveal names while it's paused, just without wishlists.

## Language

The **ES / EN** switch in the top corner changes the whole interface and is remembered per browser. Without a saved choice, pages open in the language the organizer last used, then the browser's language, falling back to Spanish.

## Put it on GitHub Pages

1. Push this repository to GitHub.
2. Open **Settings → Pages**.
3. Under **Build and deployment**, set **Source** to *Deploy from a branch*, then choose the branch and `/ (root)`, and click **Save**.
4. After a minute the app is live at `https://<your-username>.github.io/<repo>/`.

Links are built from the address the organizer is using, so create games from the GitHub Pages address, not from a local file.

## Run it locally

Open `index.html` in a browser. Links you create locally point to your own machine, so use the deployed address when you're sending links to real people.

## Customize

Everything lives in `index.html`:

- **Colors**: the CSS variables at the top (`--red`, `--bg`, `--gold`, …).
- **Text**: every user-facing string, including the share messages, lives in the `STR` table, with one entry per language.

## License

MIT
