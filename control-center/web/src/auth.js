// Supabase Auth on the page: the publishable key only lets the page sign
// in. Every analytics answer comes from orvix-admin, which checks that the
// signed-in account is the owner; the page itself grants nothing.

export function createAuth({ projectUrl, publishableKey, createClient = globalThis.supabase?.createClient }) {
  if (typeof createClient !== "function") {
    throw new Error("The Supabase client did not load.");
  }
  const client = createClient(projectUrl, publishableKey, {
    auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: false },
  });

  return {
    async session() {
      try {
        const { data } = await client.auth.getSession();
        return data?.session ?? null;
      } catch {
        return null;
      }
    },
    async token() {
      return (await this.session())?.access_token ?? null;
    },
    async signIn(email, password) {
      const { error } = await client.auth.signInWithPassword({ email, password });
      if (error) throw new Error(error.message || "Sign-in failed");
    },
    async signOut() {
      try {
        await client.auth.signOut();
      } catch {
        // The local session is cleared either way.
      }
    },
    onChange(fn) {
      return client.auth.onAuthStateChange((event) => fn(event));
    },
  };
}
