import { useEffect, useState } from "react";
import { Link } from "@tanstack/react-router";
import { Loader2, Search, UserPlus } from "lucide-react";
import { supabase } from "@/lib/supabase";

type Person = {
  id: string;
  username: string | null;
  full_name: string | null;
  avatar_url: string | null;
};

type Connection = {
  id: string;
  requester_id: string;
  receiver_id: string;
  status: "pending" | "accepted" | "declined";
};

export function FindPeople({ userId, onChanged }: { userId: string; onChanged: () => void }) {
  const [query, setQuery] = useState("");
  const [people, setPeople] = useState<Person[]>([]);
  const [links, setLinks] = useState<Record<string, Connection>>({});
  const [searching, setSearching] = useState(false);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  // Remove characters that have a special meaning in Supabase filters.
  const term = query.replace(/[%*,()"\\:@]/g, "").trim();

  useEffect(() => {
    let active = true;
    setPeople([]);
    setError(null);

    if (term.length < 2) {
      setSearching(false);
      return;
    }

    setSearching(true);
    const timer = setTimeout(async () => {
      try {
        const { data: found, error: findError } = await supabase
          .from("profiles")
          .select("id, username, full_name, avatar_url")
          .or(`username.ilike.%${term}%,full_name.ilike.%${term}%`)
          .neq("id", userId)
          .order("username")
          .limit(20);
        if (findError) throw findError;

        const { data: rows, error: linkError } = await supabase
          .from("user_connections")
          .select("id, requester_id, receiver_id, status")
          .or(`requester_id.eq.${userId},receiver_id.eq.${userId}`);
        if (linkError) throw linkError;

        if (!active) return;
        const byPerson: Record<string, Connection> = {};
        for (const row of (rows ?? []) as Connection[]) {
          byPerson[row.requester_id === userId ? row.receiver_id : row.requester_id] = row;
        }
        setLinks(byPerson);
        setPeople((found ?? []) as Person[]);
      } catch {
        if (active) setError("Search failed. Please try again.");
      } finally {
        if (active) setSearching(false);
      }
    }, 300);

    return () => {
      active = false;
      clearTimeout(timer);
    };
  }, [term, userId]);

  async function sendRequest(personId: string) {
    setBusyId(personId);
    setError(null);
    const { data, error: insertError } = await supabase
      .from("user_connections")
      .insert({ requester_id: userId, receiver_id: personId, status: "pending" })
      .select("id, requester_id, receiver_id, status")
      .single();
    if (insertError) setError("Could not send the request.");
    else setLinks((prev) => ({ ...prev, [personId]: data as Connection }));
    setBusyId(null);
  }

  async function acceptRequest(personId: string, link: Connection) {
    setBusyId(personId);
    setError(null);
    const { error: updateError } = await supabase
      .from("user_connections")
      .update({ status: "accepted" })
      .eq("id", link.id);
    if (updateError) {
      setError("Could not accept the request.");
    } else {
      setLinks((prev) => ({ ...prev, [personId]: { ...link, status: "accepted" } }));
      onChanged();
    }
    setBusyId(null);
  }

  const actionClass =
    "flex items-center gap-1.5 rounded-lg bg-gradient-brand px-3 py-1.5 text-xs font-semibold text-white disabled:opacity-50";

  return (
    <section className="rounded-2xl border border-border/60 bg-surface p-4">
      <h2 className="mb-2 font-display text-base font-semibold">Find People</h2>
      <div className="relative">
        <Search className="absolute left-3 top-1/2 h-3.5 w-3.5 -translate-y-1/2 text-muted-foreground" />
        <input
          type="search"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          aria-label="Search for people by name or username"
          placeholder="Search by name or @username…"
          className="h-9 w-full rounded-xl border border-border bg-surface-2 pl-9 pr-3 text-xs text-foreground outline-none focus:border-brand-teal"
        />
      </div>

      {error && <p className="mt-3 text-xs text-red-300">{error}</p>}
      {searching && <Loader2 className="mx-auto mt-3 h-4 w-4 animate-spin text-brand-teal" />}
      {!searching && !error && term.length >= 2 && people.length === 0 && (
        <p className="mt-3 text-xs text-muted-foreground">No members found.</p>
      )}

      <ul className="mt-3 space-y-2">
        {people.map((person) => {
          const link = links[person.id];
          const name = person.full_name || "Community Member";
          return (
            <li
              key={person.id}
              className="flex items-center justify-between gap-3 rounded-xl bg-surface-2/60 p-2.5"
            >
              <div className="flex min-w-0 items-center gap-2.5">
                {person.avatar_url ? (
                  <img src={person.avatar_url} alt="" className="h-9 w-9 rounded-full object-cover" />
                ) : (
                  <span className="grid h-9 w-9 shrink-0 place-items-center rounded-full bg-gradient-brand text-xs font-bold text-white">
                    {name.charAt(0).toUpperCase()}
                  </span>
                )}
                <div className="min-w-0">
                  <p className="truncate text-xs font-semibold">{name}</p>
                  {person.username && (
                    <Link
                      to="/share/$username"
                      params={{ username: person.username }}
                      className="text-xs text-brand-teal hover:underline"
                    >
                      @{person.username}
                    </Link>
                  )}
                </div>
              </div>

              {!link ? (
                <button
                  type="button"
                  className={actionClass}
                  disabled={busyId === person.id}
                  onClick={() => void sendRequest(person.id)}
                >
                  <UserPlus className="h-3.5 w-3.5" /> Connect
                </button>
              ) : link.status === "pending" && link.receiver_id === userId ? (
                <button
                  type="button"
                  className={actionClass}
                  disabled={busyId === person.id}
                  onClick={() => void acceptRequest(person.id, link)}
                >
                  Accept
                </button>
              ) : (
                <span className="text-xs text-muted-foreground">
                  {link.status === "accepted"
                    ? "Connected"
                    : link.status === "pending"
                      ? "Request sent"
                      : "Unavailable"}
                </span>
              )}
            </li>
          );
        })}
      </ul>
    </section>
  );
}
