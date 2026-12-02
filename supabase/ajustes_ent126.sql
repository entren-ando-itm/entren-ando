-- ENT-126 · Primeros pasos: duración de la sesión (aprobado por el PO el 2 de diciembre).
--
-- Se corre UNA vez en Supabase → SQL Editor, ANTES de instalar la versión de la app que trae
-- ENT-126: el motor de sincronización sube las filas completas de perfil_entrenamiento y, si la
-- columna no existe en la nube, Supabase rechaza la subida del perfil.
--
-- NULL = sin límite (sesión completa). Se puede correr dos veces sin error.

ALTER TABLE public.perfil_entrenamiento
  ADD COLUMN IF NOT EXISTS minutos_por_sesion integer NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'ck_perfil_entrenamiento_minutos'
  ) THEN
    ALTER TABLE public.perfil_entrenamiento
      ADD CONSTRAINT ck_perfil_entrenamiento_minutos
      CHECK (minutos_por_sesion IS NULL OR minutos_por_sesion BETWEEN 15 AND 240);
  END IF;
END $$;
