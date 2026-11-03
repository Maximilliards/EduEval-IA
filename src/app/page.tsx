export default function Home() {
  return (
    <main className="flex min-h-screen items-center justify-center bg-slate-50 px-6 py-16 text-slate-950">
      <section className="w-full max-w-2xl rounded-2xl border border-slate-200 bg-white p-8 shadow-sm sm:p-12">
        <p className="text-sm font-semibold uppercase tracking-[0.18em] text-blue-700">
          EduEVAL IA
        </p>
        <h1 className="mt-5 text-3xl font-semibold tracking-tight sm:text-4xl">
          Bienvenue sur EduEVAL IA
        </h1>
        <p className="mt-4 max-w-xl text-base leading-7 text-slate-600">
          La plateforme de préparation d’épreuves et de corrigés pour
          l’enseignement supérieur.
        </p>
      </section>
    </main>
  );
}
