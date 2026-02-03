/* CASO 1. */
SET SERVEROUTPUT ON;

/* 1. Variables BIND (tramos) */
VAR b_tramo1 NUMBER
VAR b_tramo2 NUMBER
VAR b_tramo3 NUMBER

EXEC :b_tramo1 := 500000;
EXEC :b_tramo2 := 700000;
EXEC :b_tramo3 := 900000;

/* 2. Bloque PL/SQL */
DECLARE
  /* A�o a procesar: "a�o anterior al que se ejecute el proceso" */
  v_anio_proc NUMBER(4) := EXTRACT(YEAR FROM SYSDATE) - 1;
  
  /* VARRAY de puntos
  (1) = 250, (2) = 300 extra, (3) = 550 extra, (4) = 700 extra */
  TYPE t_puntos IS VARRAY(4) OF NUMBER;
  v_puntos t_puntos := t_puntos(250, 300, 550, 700);
  
  /* Record PL/SQL */
  TYPE r_trans IS RECORD (
    numrun           cliente.numrun%TYPE,
    dvrun            cliente.dvrun%TYPE,
    cod_tipo_cliente cliente.cod_tipo_cliente%TYPE,
    nro_tarjeta      tarjeta_cliente.nro_tarjeta%TYPE,
    nro_transaccion  transaccion_tarjeta_cliente.nro_transaccion%TYPE,
    fecha_trans      transaccion_tarjeta_cliente.fecha_transaccion%TYPE,
    cod_tptran       transaccion_tarjeta_cliente.cod_tptran_tarjeta%TYPE,
    tipo_trans       tipo_transaccion_tarjeta.nombre_tptran_tarjeta%TYPE,
    monto_trans      transaccion_tarjeta_cliente.monto_transaccion%TYPE
  );
  v_reg r_trans;
  
  /* Monto total anual por RUN (con esto se calcula el tramo extra) */
  TYPE t_cache_monto_anual IS TABLE OF NUMBER INDEX BY VARCHAR2(30);
  v_monto_anual_cache t_cache_monto_anual;
  
  /* Resumen mensual */
  TYPE r_res IS RECORD (
    monto_compras    NUMBER,
    puntos_compras   NUMBER,
    monto_avances    NUMBER,
    puntos_avances   NUMBER,
    monto_savances   NUMBER,
    puntos_savances  NUMBER
  );
  TYPE t_resumen IS TABLE OF r_res INDEX BY VARCHAR2(6);
  v_resumen t_resumen;

  /* Cursor 1, sin par�metro */
  /* Se orden� por fecha, run, nro_transacci�n */
  CURSOR cr_transacciones IS
    SELECT  c.numrun,
            c.dvrun,
            c.cod_tipo_cliente,
            tc.nro_tarjeta,
            ttc.nro_transaccion,
            ttc.fecha_transaccion,
            ttc.cod_tptran_tarjeta,
            ttt.nombre_tptran_tarjeta AS tipo_transaccion,
            ttc.monto_transaccion
    FROM    transaccion_tarjeta_cliente ttc
            INNER JOIN tarjeta_cliente tc
               ON tc.nro_tarjeta = ttc.nro_tarjeta
            INNER JOIN cliente c
               ON c.numrun = tc.numrun
            INNER JOIN tipo_transaccion_tarjeta ttt
               ON ttt.cod_tptran_tarjeta = ttc.cod_tptran_tarjeta
    WHERE   EXTRACT(YEAR FROM ttc.fecha_transaccion) = v_anio_proc
    ORDER BY ttc.fecha_transaccion, c.numrun, ttc.nro_transaccion;
    
  /* CURSOR 2, con par�metro */
  /* Uso: Para insertar RESUMEN en orden ascendente por mes_anno */
  CURSOR cr_meses(p_anio NUMBER) IS
    SELECT DISTINCT TO_CHAR(ttc.fecha_transaccion, 'MMYYYY') AS mes_anno
    FROM transaccion_tarjeta_cliente ttc
    WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion)= p_anio
    ORDER BY TO_CHAR(ttc.fecha_transaccion, 'MMYYYY');

  /* Variables de c�lculo */
  v_mes_anno     VARCHAR2(6);
  v_key_run      VARCHAR2(30);
  v_monto_anual  NUMBER := 0;

  v_bloques_100k NUMBER := 0;  -- TRUNC(monto/100000)
  v_extra_100k   NUMBER := 0;  -- 0/300/550/700
  v_puntos_total NUMBER := 0;

  -- Contadores (acumulaci�n correcta)
  v_total_detalle NUMBER := 0;
  v_total_resumen NUMBER := 0;
  
  /* Todo inicializado en 0 */
  FUNCTION f_init_res RETURN r_res IS
    v r_res;
  BEGIN
    v.monto_compras   := 0; v.puntos_compras  := 0;
    v.monto_avances   := 0; v.puntos_avances  := 0;
    v.monto_savances  := 0; v.puntos_savances := 0;
    RETURN v;
  END f_init_res;
  
  BEGIN
    DBMS_OUTPUT.PUT_LINE('========================================================');
    DBMS_OUTPUT.PUT_LINE('CASO 1 - CATB | A�o a procesar: ' || v_anio_proc);
    DBMS_OUTPUT.PUT_LINE('Tramos (bind): ' || :b_tramo1 || ' - ' || :b_tramo2 || ' - ' || :b_tramo3);
    DBMS_OUTPUT.PUT_LINE('========================================================');
    
  /* TRUNCATE en tiempo de ejecuci�n */
  EXECUTE IMMEDIATE 'TRUNCATE TABLE DETALLE_PUNTOS_TARJETA_CATB';
  EXECUTE IMMEDIATE 'TRUNCATE TABLE RESUMEN_PUNTOS_TARJETA_CATB';
  
  /* Pre c�lculo: monto toal anual por cliente mediante el RUN,
     lo cual Permite deducir el tramo extra */
  FOR r IN (
    SELECT tc.numrun, NVL(SUM(ttc.monto_transaccion), 0) AS total_anual
      FROM tarjeta_cliente tc
     INNER JOIN transaccion_tarjeta_cliente ttc
        ON ttc.nro_tarjeta = tc.nro_tarjeta
     WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion) = v_anio_proc
     GROUP BY tc.numrun
  ) LOOP
    v_monto_anual_cache(TO_CHAR(r.numrun)) := r.total_anual;
  END LOOP;
  
  /* Procesamiento masivo: DETALLE + acumulaci�n de RESUMEN */
  FOR t IN cr_transacciones LOOP
    /* Cargar RECORD */
    v_reg.numrun           := t.numrun;
    v_reg.dvrun            := t.dvrun;
    v_reg.cod_tipo_cliente := t.cod_tipo_cliente;
    v_reg.nro_tarjeta      := t.nro_tarjeta;
    v_reg.nro_transaccion  := t.nro_transaccion;
    v_reg.fecha_trans      := t.fecha_transaccion;
    v_reg.cod_tptran       := t.cod_tptran_tarjeta;
    v_reg.tipo_trans       := t.tipo_transaccion;
    v_reg.monto_trans      := t.monto_transaccion;
    
    /* Base: 250 puntos por cada 100.000 del monto solicitado (sin inter�s) */
    v_bloques_100k := TRUNC(v_reg.monto_trans / 100000);
    v_puntos_total := v_bloques_100k * v_puntos(1);
    
    /* Extra: S�lo tipo cliente 30 y 40 */
    v_extra_100k := 0;
    
    IF v_reg.cod_tipo_cliente IN (30, 40) THEN
      v_key_run := TO_CHAR(v_reg.numrun);
      v_monto_anual := NVL(v_monto_anual_cache(v_key_run), 0);
      
      /* Tramos correctos:
         T1: 500.000 a 700.000 (incluye 700.000)
         T2: 700.001 a 900.000 (equivale a > 700.000 y <= 900.000)
         T3: > 900.000 */
      IF v_monto_anual BETWEEN :b_tramo1 AND :b_tramo2 THEN
        v_extra_100k := v_puntos(2); -- 300
      ELSIF v_monto_anual > :b_tramo2 AND v_monto_anual <= :b_tramo3 THEN
        v_extra_100k := v_puntos(3); -- 550
      ELSIF v_monto_anual > :b_tramo3 THEN
        v_extra_100k := v_puntos(4); -- 700
      END IF;

      v_puntos_total := v_puntos_total + (v_bloques_100k * v_extra_100k);
    END IF;   
    
    /* Insert DETALLE */
    INSERT INTO detalle_puntos_tarjeta_catb
      (numrun, dvrun, nro_tarjeta, nro_transaccion, fecha_transaccion,
       tipo_transaccion, monto_transaccion, puntos_allthebest)
    VALUES
      (v_reg.numrun, v_reg.dvrun, v_reg.nro_tarjeta, v_reg.nro_transaccion, v_reg.fecha_trans,
       v_reg.tipo_trans, v_reg.monto_trans, v_puntos_total);

    v_total_detalle := v_total_detalle + 1;
    
    /* Acumulaci�n RESUMEN por mes_anno */
    v_mes_anno := TO_CHAR(v_reg.fecha_trans, 'MMYYYY');
    
    IF NOT v_resumen.EXISTS(v_mes_anno) THEN
      v_resumen(v_mes_anno) := f_init_res();
    END IF;
    
    /* cod_tptran: 101 = compras, 102 = avance, 103 = super avance */
    IF v_reg.cod_tptran = 101 THEN
      v_resumen(v_mes_anno).monto_compras  := v_resumen(v_mes_anno).monto_compras + v_reg.monto_trans;
      v_resumen(v_mes_anno).puntos_compras := v_resumen(v_mes_anno).puntos_compras + v_puntos_total;
    ELSIF v_reg.cod_tptran = 102 THEN
      v_resumen(v_mes_anno).monto_avances  := v_resumen(v_mes_anno).monto_avances + v_reg.monto_trans;
      v_resumen(v_mes_anno).puntos_avances := v_resumen(v_mes_anno).puntos_avances + v_puntos_total;
    ELSIF v_reg.cod_tptran = 103 THEN
      v_resumen(v_mes_anno).monto_savances  := v_resumen(v_mes_anno).monto_savances + v_reg.monto_trans;
      v_resumen(v_mes_anno).puntos_savances := v_resumen(v_mes_anno).puntos_savances + v_puntos_total;
    END IF;

  END LOOP;
  
  /* Insert RESUMEN en orden ascendente por mes_anno
     usando CURSOR con par�metro (cr_meses) */
  FOR m IN cr_meses(v_anio_proc) LOOP
    v_mes_anno := m.mes_anno;

    IF NOT v_resumen.EXISTS(v_mes_anno) THEN
      v_resumen(v_mes_anno) := f_init_res();
    END IF;

    INSERT INTO resumen_puntos_tarjeta_catb
      (mes_anno,
       monto_total_compras, total_puntos_compras,
       monto_total_avances, total_puntos_avances,
       monto_total_savances, total_puntos_savances)
    VALUES
      (v_mes_anno,
       v_resumen(v_mes_anno).monto_compras,  v_resumen(v_mes_anno).puntos_compras,
       v_resumen(v_mes_anno).monto_avances,  v_resumen(v_mes_anno).puntos_avances,
       v_resumen(v_mes_anno).monto_savances, v_resumen(v_mes_anno).puntos_savances);

    v_total_resumen := v_total_resumen + 1;
  END LOOP;

  COMMIT;

  DBMS_OUTPUT.PUT_LINE('OK - Inserts DETALLE: ' || v_total_detalle);
  DBMS_OUTPUT.PUT_LINE('OK - Inserts RESUMEN: ' || v_total_resumen);
  DBMS_OUTPUT.PUT_LINE('Proceso finalizado correctamente.');

EXCEPTION
  WHEN OTHERS THEN
    ROLLBACK;
    DBMS_OUTPUT.PUT_LINE('ERROR: ROLLBACK ejecutado. Detalle: ' || SQLERRM);
    RAISE;
END;
/
SHOW ERRORS;

SELECT EXTRACT(YEAR FROM fecha_transaccion) AS anio, COUNT(*) AS filas
FROM detalle_puntos_tarjeta_catb
GROUP BY EXTRACT(YEAR FROM fecha_transaccion)
ORDER BY anio;

SELECT
  numrun,
  dvrun,
  nro_tarjeta,
  nro_transaccion,
  fecha_transaccion,
  tipo_transaccion,
  monto_transaccion,
  puntos_allthebest
FROM detalle_puntos_tarjeta_catb
ORDER BY fecha_transaccion, numrun, nro_transaccion;


SELECT *
FROM resumen_puntos_tarjeta_catb
ORDER BY TO_DATE(mes_anno, 'MMYYYY');

-- [CASO 2]
DECLARE
    -- Declarar año de proceso
    v_anio_proceso NUMBER := EXTRACT(YEAR FROM SYSDATE);

    -- Declarar cursor de clientes
CURSOR c_clientes IS
    SELECT 
        c.numrun,
        c.dvrun,
        tc.nro_tarjeta,
        ttc.nro_transaccion,
        ttc.fecha_transaccion,
        ttt.nombre_tptran_tarjeta,
        ttc.monto_total_transaccion,
        ttc.monto_total_transaccion * tsa.porc_aporte_sbif / 100 AS aporte_sbif
    FROM cliente c
    JOIN tarjeta_cliente tc 
        ON tc.numrun = c.numrun
    JOIN transaccion_tarjeta_cliente ttc 
        ON ttc.nro_tarjeta = tc.nro_tarjeta
    JOIN tipo_transaccion_tarjeta ttt
        ON ttt.cod_tptran_tarjeta = ttc.cod_tptran_tarjeta
    JOIN TRAMO_APORTE_SBIF tsa ON ttc.monto_total_transaccion BETWEEN tsa.tramo_inf_av_sav AND tsa.tramo_sup_av_sav
    WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion) = v_anio_proceso;

    -- Declarar cursor de resumen
CURSOR c_resumen IS
SELECT
    TO_CHAR(ttc.fecha_transaccion, 'MMYYYY') AS mes_anno,
    ttt.nombre_tptran_tarjeta AS tipo_transaccion,
    SUM(ttc.monto_total_transaccion) AS monto_total_transacciones,
    ROUND(SUM(ttc.monto_total_transaccion * tsa.porc_aporte_sbif / 100)) AS total_aporte_sbif
FROM transaccion_tarjeta_cliente ttc
JOIN tipo_transaccion_tarjeta ttt 
    ON ttt.cod_tptran_tarjeta = ttc.cod_tptran_tarjeta
JOIN tramo_aporte_sbif tsa 
    ON ttc.monto_total_transaccion 
       BETWEEN tsa.tramo_inf_av_sav AND tsa.tramo_sup_av_sav
WHERE ttc.cod_tptran_tarjeta IN (102, 103)
GROUP BY
    TO_CHAR(ttc.fecha_transaccion, 'MMYYYY'),
    ttt.nombre_tptran_tarjeta
ORDER BY
    TO_CHAR(ttc.fecha_transaccion, 'MMYYYY');

-- Declarar record de clientes
TYPE r_clientes IS RECORD(
    numrun cliente.numrun%TYPE,
    dvrun cliente.dvrun%TYPE,
    nro_tarjeta tarjeta_cliente.nro_tarjeta%TYPE,
    nro_transaccion transaccion_tarjeta_cliente.nro_transaccion%TYPE,
    fecha_transaccion transaccion_tarjeta_cliente.fecha_transaccion%TYPE,
    nombre_tptran_tarjeta tipo_transaccion_tarjeta.nombre_tptran_tarjeta%TYPE,
    monto_total_transaccion transaccion_tarjeta_cliente.monto_total_transaccion%TYPE,
    aporte_sbif NUMBER
);

    v_clientes r_clientes;

-- Declarar record de resumen
TYPE r_resumen IS RECORD(
    mes_anno VARCHAR2(6),
    tipo_transaccion tipo_transaccion_tarjeta.nombre_tptran_tarjeta%TYPE,
    monto_total_transacciones transaccion_tarjeta_cliente.monto_total_transaccion%TYPE,
    total_aporte_sbif NUMBER
);

    v_resumen r_resumen;

BEGIN
    -- TRUNCATE DETALLE_APORTE_SBIF
    EXECUTE IMMEDIATE 'TRUNCATE TABLE DETALLE_APORTE_SBIF';

    -- Abrir cursor c_clientes
    OPEN c_clientes;
    LOOP
        FETCH c_clientes INTO v_clientes;
        EXIT WHEN c_clientes%NOTFOUND;

        INSERT INTO detalle_aporte_sbif (
            numrun,
            dvrun,
            nro_tarjeta,
            nro_transaccion,
            fecha_transaccion,
            tipo_transaccion,
            monto_transaccion,
            aporte_sbif
        ) VALUES (
            v_clientes.numrun,
            v_clientes.dvrun,
            v_clientes.nro_tarjeta,
            v_clientes.nro_transaccion,
            v_clientes.fecha_transaccion,
            v_clientes.nombre_tptran_tarjeta,
            v_clientes.monto_total_transaccion,
            v_clientes.aporte_sbif
        );

    END LOOP;
    CLOSE c_clientes; -- Cerrar cursor c_clientes

    -- Abrir cursor c_resumen
    OPEN c_resumen;
    LOOP
        FETCH c_resumen INTO v_resumen;
        EXIT WHEN c_resumen%NOTFOUND;

        INSERT INTO resumen_aporte_sbif (
            mes_anno,
            tipo_transaccion,
            monto_total_transacciones,
            aporte_total_abif
        ) VALUES (
            v_resumen.mes_anno,
            v_resumen.tipo_transaccion,
            v_resumen.monto_total_transacciones,
            v_resumen.total_aporte_sbif
        );

    END LOOP;
    CLOSE c_resumen; -- Cerrar cursor c_resumen

    COMMIT;
    DBMS_OUTPUT.PUT_LINE('Proceso finalizado correctamente.');

    EXCEPTION
    WHEN OTHERS THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('Error en el proceso SBIF: ' || SQLERRM);
        RAISE;


END;
/

SELECT *
FROM DETALLE_APORTE_SBIF;

SELECT *
FROM RESUMEN_APORTE_SBIF
ORDER BY mes_anno;