# 🎁 Amigo Secreto · Secret Santa

A one-page Secret Santa app in Spanish and English. The organizer types in names and taps **Sortear / Draw names**, and everyone gets a private link that shows them who they're gifting. Nobody needs an account or an app.

## How it works

1. **The organizer** opens the site, adds names (pasting a whole list works too), and can add a budget, a date, a message, and gift hints.
2. **Optional rules** keep couples or housemates from drawing each other.
3. **Draw names**: each person gets their own link, sent by WhatsApp, the phone's share sheet, or copy and paste.
4. **Each participant** opens their link, taps the gift 🎁, and sees their person plus the event details.

Each assignment is encoded inside that person's link, after the `#`, so it never gets sent to any server, GitHub included. The organizer's draft is saved in their own browser so a page refresh doesn't lose it.

## Wishlists

Each participant can write a wishlist with gift ideas and optional links, and whoever draws them sees it on their reveal page. The organizer can send everyone a link to fill theirs in before the draw (**📝 Pedir listas de deseos / Ask for wishlists**), and every reveal link also lets its owner edit their own list at any time. A changed list shows up for the gifter even if their link was sent long before.

Wishlists are the one part stored online, in a free [Supabase](https://supabase.com) project. The draw itself never leaves the links. To turn wishlists on:

1. Create a Supabase project.
2. In its **SQL Editor**, run [`supabase/setup.sql`](supabase/setup.sql) once.
3. From **Project Settings → API Keys**, copy the **Project URL** and the **publishable** key (or the legacy **anon** key) into `WISH_API` and `WISH_KEY` near the top of the script in `index.html`. Both are meant to be public. Never use the secret / `service_role` key.

With those two left empty, the app works as before without wishlists. A free Supabase project pauses after a week or so with no traffic. Un-pause it from the dashboard before the next gift exchange. While it's paused, links still reveal names, just without wishlists.

> The encoding hides names from a casual glance at the URL. It is not strong encryption. That's plenty for an office or family gift exchange.

## Language

The **ES / EN** switch in the top corner changes the whole interface and is remembered per browser. Without a saved choice, the app follows the browser's language and falls back to Spanish. Each link carries the organizer's language, so a participant sees their reveal in the language the organizer used unless they've picked one themselves.

## Put it on GitHub Pages

1. Push this repository to GitHub.
2. Open **Settings → Pages**.
3. Under **Build and deployment**, set **Source** to *Deploy from a branch*, then choose the branch and `/ (root)`, and click **Save**.
4. After a minute the app is live at `https://<your-username>.github.io/<repo>/`.

Links are built from the address the organizer is using, so draw names from the GitHub Pages address, not from a local file.

## Run it locally

Open `index.html` in a browser. Links you create locally point to your own machine, so use the deployed address when you're sending links to real people.

## Customize

Everything lives in `index.html`:

- **Colors**: the CSS variables at the top (`--red`, `--bg`, `--gold`, …).
- **Text**: every user-facing string, including the share message, lives in the `STR` table, with one entry per language.

## License

MIT
