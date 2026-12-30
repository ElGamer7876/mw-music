"use strict";

const elemento = id => document.getElementById(id);
const proveedores = { jamendo: "Jamendo", audius: "Audius", archive: "Internet Archive", navidrome: "Navidrome", azuracast: "AzuraCast" };
const estados = { pending: "Pendiente", active: "Activa", expired: "Vencida" };
const errores = {
  http: "Respuesta HTTP", http_medios: "Respuesta HTTP de medios",
  conexion: "Error de conexión", tiempo_agotado: "Tiempo de espera agotado",
  respuesta_incompleta: "Respuesta incompleta", respuesta_invalida: "Respuesta inválida",
  respuesta_demasiado_grande: "Respuesta demasiado grande", json_invalido: "JSON inválido",
  jamendo_api: "Error de la API de Jamendo", subsonic_api: "Error de la API Subsonic",
  medio_invalido: "Respuesta de medios inválida"
};
let credencial = "";
let ocupado = false;
let generacion = 0;

const fecha = timestamp => new Date(timestamp * 1000).toLocaleString("es-MX");
function errorProveedor(error) {
  return [errores[error.kind] || error.kind, error.upstream_code].filter(valor => valor != null).join(" · ");
}

function mensaje(texto, esError = false) {
  const aviso = elemento("mensaje");
  aviso.textContent = texto;
  aviso.dataset.error = String(esError);
}

function cerrar() {
  generacion += 1;
  credencial = "";
  elemento("panel").hidden = true;
  elemento("acciones").hidden = true;
  elemento("acceso").hidden = false;
  elemento("clave").value = "";
  elemento("codigo").value = "";
  elemento("entrega").hidden = true;
  for (const id of ["proveedores", "dispositivos", "errores"]) elemento(id).replaceChildren();
}

async function solicitar(ruta, metodo = "GET", datos) {
  const headers = { Authorization: "Bearer " + credencial };
  const opciones = { method: metodo, headers };
  if (datos !== undefined) {
    headers["Content-Type"] = "application/json";
    opciones.body = JSON.stringify(datos);
  }
  const respuesta = await fetch("/admin/api/" + ruta, opciones);
  if (respuesta.status === 401) {
    cerrar();
    throw new Error("Clave administrativa inválida.");
  }
  if (!respuesta.ok) {
    const detalle = {
      400: "Revisa los datos ingresados.", 404: "La función o el registro no está disponible.",
      409: "Se alcanzó el límite de autorizaciones.", 429: "Límite de solicitudes alcanzado. Intenta en un minuto.",
      503: "El servidor no pudo completar el cambio."
    };
    throw new Error(detalle[respuesta.status] || "El servidor devolvió HTTP " + respuesta.status + ".");
  }
  return respuesta.status === 204 ? null : respuesta.json();
}

function boton(texto, accion) {
  const control = document.createElement("button");
  control.type = "button";
  control.textContent = texto;
  control.addEventListener("click", () => ejecutar(accion, control));
  return control;
}

function fila(valores, ...acciones) {
  const tr = document.createElement("tr");
  for (const valor of valores) tr.insertCell().textContent = valor;
  tr.insertCell().append(...acciones);
  return tr;
}

function cargarAnaliticas(datos) {
  const seccion = elemento("analiticas");
  if (!datos) { seccion.textContent = "Recepción desactivada."; return; }
  const resumen = document.createElement("p");
  resumen.textContent = "Últimos " + datos.days + " días. UID voluntarios contados hoy: " + datos.uids_today + ".";
  const metricas = [
    ["Funciones utilizadas", datos.features, {library: "Biblioteca local", online_search: "Búsqueda en línea", local_playback: "Reproducción local", online_playback: "Reproducción en línea", queue: "Cola personal", pause: "Pausa"}],
    ["Tiempo de inicio", datos.startup, {under_two_seconds: "Menos de 2 s", under_five_seconds: "De 2 a 4 s", five_seconds_or_more: "5 s o más", failed: "Error"}],
    ["Idioma de los informes", datos.languages, {en: "Inglés", esn: "Español", vie: "Vietnamita", ptb: "Portugués", rus: "Ruso", other: "Otro"}],
  ];
  seccion.replaceChildren(resumen);
  for (const [titulo, conteo, nombres] of metricas) {
    const encabezado = document.createElement("h3");
    encabezado.textContent = titulo;
    const lista = document.createElement("ul");
    for (const [id, total] of Object.entries(conteo)) {
      const fila = document.createElement("li");
      fila.textContent = (nombres[id] || id) + " · " + total;
      lista.append(fila);
    }
    if (!lista.children.length) {
      const fila = document.createElement("li");
      fila.textContent = "Sin informes.";
      lista.append(fila);
    }
    seccion.append(encabezado, lista);
  }
}

async function cargar() {
  const vigente = generacion;
  const datos = await solicitar("status");
  if (vigente !== generacion) return;
  cargarAnaliticas(datos.analytics);
  elemento("proveedores").replaceChildren(...datos.providers.map((proveedor) => {
    if (proveedor.allowed === false) {
      return fila([proveedores[proveedor.id], "Deshabilitado en el servidor", "Sin comprobar"]);
    }
    const ruta = "providers/" + proveedor.id;
    const ultima = proveedor.last_check;
    const verificacion = ultima ? (ultima.error ? errorProveedor(ultima.error) : "Correcta") + " · " + fecha(ultima.at) : "Sin comprobar";
    const estado = !proveedor.enabled ? "Deshabilitado" : proveedor.configured ? "Habilitado" : "Sin configurar";
    const opciones = [boton(proveedor.enabled ? "Deshabilitar" : "Habilitar", async () => {
      await solicitar(ruta, "PUT", { enabled: !proveedor.enabled });
      await cargar();
    })];
    if (proveedor.configured) opciones.push(boton("Comprobar", async () => {
      const resultado = await solicitar(ruta + "/check", "POST");
      await cargar();
      if (resultado.error) mensaje(errorProveedor(resultado.error), true);
      else mensaje("Conexión comprobada.");
    }));
    return fila([proveedores[proveedor.id], estado, verificacion], ...opciones);
  }));
  for (const [campo, valor] of Object.entries(datos.limits)) elemento("limites").elements[campo].value = valor;
  elemento("dispositivos").replaceChildren(...datos.devices.map(dispositivo =>
    fila([dispositivo.label, estados[dispositivo.status], fecha(dispositivo.expires_at)], boton("Revocar", async () => {
      if (!window.confirm("¿Revocar el acceso de " + dispositivo.label + "?")) return;
      await solicitar("devices/" + encodeURIComponent(dispositivo.id), "DELETE");
      await cargar();
    }))
  ));
  const lista = document.createElement("ul");
  lista.className = "errores";
  for (const evento of datos.errors) {
    const item = document.createElement("li");
    item.textContent = fecha(evento.at) + " · " + proveedores[evento.provider] + " · " + errorProveedor(evento.error);
    lista.append(item);
  }
  elemento("errores").replaceChildren(datos.errors.length ? lista : "Sin errores registrados.");
  elemento("panel").hidden = false;
  elemento("acciones").hidden = false;
  elemento("acceso").hidden = true;
}

async function ejecutar(accion, control) {
  if (ocupado) return;
  ocupado = true;
  if (control) control.disabled = true;
  mensaje("");
  try {
    await accion();
  } catch (error) {
    mensaje(error.message || "Error de conexión.", true);
  } finally {
    ocupado = false;
    if (control) control.disabled = false;
  }
}

elemento("acceso").addEventListener("submit", evento => {
  evento.preventDefault();
  ejecutar(async () => {
    credencial = elemento("clave").value;
    elemento("clave").value = "";
    await cargar();
  }, evento.submitter);
});
elemento("actualizar").addEventListener("click", evento => ejecutar(cargar, evento.currentTarget));
elemento("salir").addEventListener("click", () => {
  cerrar();
  mensaje("Sesión cerrada.");
});
elemento("limites").addEventListener("submit", evento => {
  evento.preventDefault();
  ejecutar(async () => {
    const limites = Object.fromEntries(Array.from(new FormData(elemento("limites")), ([clave, valor]) => [clave, Number(valor)]));
    if (limites.client_per_minute > limites.global_per_minute) throw new Error("El límite por cliente debe respetar el límite global.");
    await solicitar("limits", "PUT", limites);
    await cargar();
    mensaje("Límites guardados.");
  }, evento.submitter);
});
elemento("nuevo").addEventListener("submit", evento => {
  evento.preventDefault();
  ejecutar(async () => {
    const vigente = generacion;
    const dispositivo = await solicitar("devices", "POST", { label: elemento("etiqueta").value.trim() });
    if (vigente !== generacion) return;
    elemento("codigo").value = dispositivo.code;
    elemento("etiqueta").value = "";
    elemento("entrega").hidden = false;
    await cargar();
  }, evento.submitter);
});
elemento("copiar").addEventListener("click", evento => ejecutar(async () => {
  const codigo = elemento("codigo");
  if (navigator.clipboard) {
    try {
      await navigator.clipboard.writeText(codigo.value);
      mensaje("Código copiado.");
      return;
    } catch {
      // La selección manual también funciona si el navegador bloquea el portapapeles.
    }
  }
  codigo.select();
  mensaje("Código seleccionado. Usa Ctrl+C para copiarlo.");
}, evento.currentTarget));
