# Kubernetes explicado con Noreste Grill

- [Parte 1. La base](#parte-1-la-base): contenedor, pod, Deployment y Service.
- [Parte 2. Preguntas generales](#parte-2-preguntas-generales): ConfigMap, `apply`, producción, Docker, reinicios y Windows.
- [Parte 3. Cómo se aplicó en esta app](#parte-3-cómo-se-aplicó-en-esta-app): el front separado, los Secrets y el recorrido de un login.
- [Parte 4. Hacerlo solo](#parte-4-hacerlo-solo): receta, plantilla, errores comunes y ejercicios.

---

## Parte 1. La base

La idea central: **Docker ejecuta contenedores. Kubernetes se encarga de que sigan ejecutándose como tú pediste.**

Con Docker das órdenes: "arranca este contenedor". Con Kubernetes describes un resultado: "quiero 1 copia del back corriendo". Kubernetes compara todo el tiempo lo que pediste con lo que hay, y corrige la diferencia.

### De la imagen al pod

| Concepto | Qué es | En este proyecto |
|---|---|---|
| **Imagen** | Un paquete con la app y todo lo que necesita. No se ejecuta, es el molde. | `noreste-back:1.0` |
| **Contenedor** | Una imagen en ejecución. | Flask corriendo |
| **Pod** | La unidad mínima de Kubernetes: una envoltura con uno o más contenedores y una IP propia. | `back-696c974bbf-zb26m` |

Kubernetes no maneja contenedores sueltos, maneja pods. Lo normal es **un contenedor por pod**, y así está aquí.

¿Por qué no meter front, back y base de datos en un solo pod? Porque un pod se crea, se borra y se multiplica entero. Para tener 3 copias del front acabarías con 3 bases de datos, y actualizar el front reiniciaría MySQL.

### Los pods son desechables

Un pod no se repara, se reemplaza. El nuevo tiene otro nombre y otra IP. Eso crea dos problemas, y cada uno tiene su pieza:

| Problema | Solución |
|---|---|
| Si el pod desaparece, ¿quién crea otro? | El **Deployment** |
| Si la IP cambia, ¿cómo lo encuentran los demás? | El **Service**: un nombre fijo que siempre lleva al pod actual |

El Service encuentra sus pods por **etiquetas**. En [k8s/back.yaml](k8s/back.yaml), el pod lleva `app: back` y el Service busca `app: back`. Si no coinciden, el Service no lleva a ningún lado.

### El clúster

Un **clúster** es el conjunto de máquinas que controla Kubernetes. Cada máquina es un **nodo**. Minikube crea un clúster de un solo nodo, que en tu equipo vive dentro de un contenedor de Docker:

```
Windows
└── Docker Desktop
    └── contenedor "minikube"  (el nodo)
        ├── piezas de Kubernetes
        ├── pod front  →  Nginx
        ├── pod back   →  Flask
        └── pod db     →  MySQL
```

Estas son las piezas de Kubernetes que hacen el trabajo. Puedes verlas con `kubectl -n kube-system get pods`, salvo el kubelet, que no es un pod:

| Pieza | Trabajo |
|---|---|
| **API server** | Recibe las órdenes de `kubectl` |
| **etcd** | La base de datos donde Kubernetes guarda lo que pediste |
| **Controller manager** | Compara lo pedido con lo real y corrige |
| **Scheduler** | Elige en qué nodo va cada pod |
| **kubelet** | Arranca y vigila los contenedores de su nodo |

---

## Parte 2. Preguntas generales

### 1. ¿Qué es un ConfigMap?

Es un objeto que guarda **configuración que no es secreta**, separada de la imagen. Puede contener valores sueltos o archivos completos, hasta 1 MB. Los pods lo reciben como variables de entorno o como archivos.

Aquí guarda `schema.sql`. El comando lo copió al clúster:

```bash
kubectl create configmap noreste-schema --from-file=database/schema.sql
```

Y [k8s/db.yaml](k8s/db.yaml) lo coloca como archivo dentro del pod, en la carpeta `/docker-entrypoint-initdb.d`. La imagen de MySQL ejecuta los `.sql` de esa carpeta la primera vez que arranca.

Es una **copia**: si editas `schema.sql` en tu proyecto, el ConfigMap no se entera. Además, MySQL solo lo ejecuta con el disco vacío. Para cargar un esquema nuevo hay que empezar de cero, **y eso borra los datos**:

```bash
kubectl delete -f k8s/db.yaml
kubectl delete configmap noreste-schema
kubectl create configmap noreste-schema --from-file=database/schema.sql
kubectl apply -f k8s/db.yaml
```

### 2. ¿`kubectl apply` es como `docker compose up`?

Se parecen: los dos leen YAML y crean lo que describe. Estas son las diferencias:

| | `docker compose up` | `kubectl apply` |
|---|---|---|
| ¿Construye imágenes? | Sí, con `build: .` | No, la imagen ya debe existir |
| ¿Quién arranca los contenedores? | Docker, en tu máquina | El clúster, en cualquiera de sus nodos |
| ¿Espera a que todo esté listo? | Puede, con `depends_on` | No, solo registra el pedido |
| ¿Después? | Docker solo reinicia contenedores caídos | Kubernetes mantiene todo lo que pediste |

`apply` le entrega tu pedido al API server y termina. El trabajo ocurre después, por eso luego miras con `kubectl get pods`.

Puedes repetir `apply` cuantas veces quieras: solo cambia lo que sea diferente. Lo que no hace es borrar un objeto porque lo quites del YAML; para eso está `kubectl delete`.

### 3. ¿Cómo funciona en producción real?

Los conceptos y casi todo el YAML son los mismos. Cambia lo que hay alrededor:

| | Aquí | En producción |
|---|---|---|
| **Clúster** | Minikube, 1 nodo | Varios nodos, normalmente de un proveedor: EKS (AWS), GKE (Google) o AKS (Azure) |
| **Imágenes** | `minikube image load` | Se suben a un registro (Docker Hub, ECR...) y los nodos las descargan |
| **Entrada de usuarios** | `kubectl port-forward` | Balanceador de carga + Ingress o Gateway, con dominio y HTTPS |
| **Copias** | 1 pod de cada uno | Varios pods de front y back, en nodos distintos |
| **Base de datos** | Un pod con disco local | A menudo fuera del clúster, en un servicio administrado como RDS |
| **Secrets** | Un comando a mano | Un gestor de secretos, con acceso restringido |
| **Despliegue** | Tú escribes los comandos | Un proceso automático (CI/CD) |

Así viaja la petición de un cliente:

```
Cliente → Balanceador → Ingress → Service front → uno de los pods front
                                                        ↓
              Base de datos ← uno de los pods back ← Service back
```

Y así se publica un cambio:

1. Subes el código a git.
2. El CI ejecuta las pruebas, construye la imagen `noreste-back:1.1` y la sube al registro.
3. Se cambia la versión en el YAML y se aplica.
4. Kubernetes arranca el pod nuevo y **solo cuando está listo** quita el viejo. Si el nuevo falla al arrancar, el viejo sigue atendiendo.

Si se cae un nodo entero, Kubernetes crea sus pods en otro nodo. Por defecto espera unos 5 minutos, y por eso se tienen varias copias: las demás siguen atendiendo mientras tanto.

**Esta app todavía no está lista para producción:**

- Flask corre con su servidor de desarrollo y `debug=True`; debería usar Waitress, que ya está en `requirements.txt`.
- Las contraseñas de los usuarios se guardan en texto plano.
- `/api/usuarios` responde sin haber iniciado sesión.

### 4. ¿Cuál es la diferencia con usar solo Docker?

No compiten: **Docker construye las imágenes y Kubernetes las ejecuta y administra.** Aquí usaste los dos.

| Situación | Docker / Compose | Kubernetes |
|---|---|---|
| Se cae un contenedor | Lo reinicia, si pusiste `restart` | Lo reinicia |
| Borras un contenedor | Se queda borrado | Crea otro pod |
| Se apaga la máquina | La app se cae | Los pods pasan a otro nodo |
| Necesitas 5 copias | Posible, en una sola máquina | `replicas: 5`, repartidas entre nodos |
| Publicas una versión | Normalmente hay un corte | Cambio gradual |
| Dificultad | Baja | Alta |

Para desarrollar, o para una app pequeña en un servidor, Compose suele ser suficiente. Kubernetes compensa cuando necesitas varias máquinas, muchas copias o que la app no se caiga.

### 5. ¿Cómo reinicia Kubernetes un pod? ¿Dónde se configura?

Hay dos mecanismos distintos:

| Qué pasó | Quién actúa | Qué hace | Dónde se configura |
|---|---|---|---|
| El **contenedor** se cerró | El kubelet | Lo reinicia en el **mismo** pod. Sube `RESTARTS`. | `restartPolicy: Always`. Es el valor por defecto, por eso no aparece en los YAML. |
| El **pod** desapareció | El Deployment | Crea un pod **nuevo**, con otro nombre | `replicas: 1` en cada Deployment |

El Deployment lo hace a través de un **ReplicaSet**, que es quien cuenta los pods. Por eso el nombre tiene tres partes:

```
back - 696c974bbf - zb26m
 │         │          └── este pod
 │         └── ReplicaSet (una versión del Deployment)
 └── Deployment
```

Si un contenedor falla una y otra vez, Kubernetes espera cada vez más entre intentos. Ese estado es `CrashLoopBackOff`.

Kubernetes nota que un proceso se cerró, pero no que se quedó colgado. Para eso existen las **sondas** (*probes*):

- `livenessProbe`: si falla, reinicia el contenedor. Aquí no la usamos.
- `readinessProbe`: si falla, no reinicia, solo deja de mandarle tráfico. La tiene `db`, para no recibir conexiones hasta que MySQL responda.

### 6. ¿Se puede usar en Windows o solo desde WSL?

Se puede usar en Windows. `minikube` y `kubectl` tienen versión para Windows, y Docker Desktop trae su propio Kubernetes, que se activa en su configuración. Los YAML son los mismos.

Los contenedores de Linux necesitan un núcleo Linux, así que por debajo siempre hay uno. En tu equipo lo pone WSL 2, aunque escribas los comandos en PowerShell.

Tu clúster se creó desde Debian, y los datos para conectarse a él están ahí, en `~/.kube/config`. Por eso el `kubectl` de PowerShell no lo ve. **Sigue usando Debian para esta práctica.**

---

## Parte 3. Cómo se aplicó en esta app

### 7. ¿Cómo se separó el front, si en Docker estaba unido al back?

No era obligatorio que estuvieran unidos: Flask hacía dos trabajos.

1. Entregar las **páginas**: `/usuarios` devolvía `usuarios.html`.
2. Entregar los **datos**: `/api/usuarios` devuelve un JSON.

El primero lo puede hacer cualquier servidor web. Lo único que ataba las páginas a Flask era esta instrucción de Jinja, que Nginx no entiende:

```html
<script src="{{ url_for('static', filename='JS/auth.js') }}"></script>
```

Solo sirve para escribir una ruta. Así que [frontend/Dockerfile](frontend/Dockerfile) la reemplaza al construir la imagen, sin tocar tus archivos originales:

```html
<script src="/static/JS/auth.js"></script>
```

Después, [frontend/nginx.conf](frontend/nginx.conf) reparte las peticiones:

| El navegador pide | Responde |
|---|---|
| `/usuarios`, `/gerente`, `/static/...` | Nginx, con sus propios archivos |
| `/api/...`, `/docs`, `/openapi.json` | Flask, porque Nginx le reenvía la petición |

El JavaScript no cambió: usa rutas como `fetch("/api/login")`, que van al mismo sitio que sirvió la página. El navegador solo habla con Nginx y no sabe que Flask existe.

**¿Siempre es así de fácil?** No. Si las páginas usaran Jinja para mostrar datos, como `{{ usuario.nombre }}` o `{% for mesa in mesas %}`, habría que pasar primero esa parte a JavaScript.

Tu `docker-compose.yml` sigue funcionando igual que antes, porque la imagen del back conserva las páginas. También podrías hacer esta misma separación en Compose: no depende de Kubernetes.

### 8. ¿Dónde se guardan los Secrets y cómo se usan?

Se guardan **dentro del clúster, en etcd**, la base de datos de Kubernetes. No hay ningún archivo en el proyecto, y si ejecutas `minikube delete` se pierden. Este es el recorrido de la contraseña:

```
.env  →  Secret "noreste-secret"  →  variable DB_PASSWORD  →  os.getenv("DB_PASSWORD")
(tu PC)       (en el clúster)          (en el pod back)         (backend/db.py)
```

**Paso 1.** Este comando copió cada línea de `.env` a un Secret:

```bash
kubectl create secret generic noreste-secret --from-env-file=.env
```

**Paso 2.** [k8s/back.yaml](k8s/back.yaml) pide un valor por su nombre. El YAML dice dónde está la contraseña, no cuál es, y por eso se puede subir a git:

```yaml
- name: DB_PASSWORD            # variable que verá Flask
  valueFrom:
    secretKeyRef:
      name: noreste-secret     # qué Secret
      key: DB_PASSWORD         # qué valor
```

**Paso 3.** Flask la lee con `os.getenv`, igual que hacía con Compose.

Para ver un valor guardado:

```bash
kubectl get secret noreste-secret -o jsonpath='{.data.DB_NAME}' | base64 -d; echo
```

Tres cosas que conviene saber:

- **No está cifrado.** Está en base64, que cualquiera puede revertir, como acabas de hacer. Lo que lo protege es limitar quién puede leer Secrets en el clúster.
- **También es una copia.** Cambiar `.env` no cambia el Secret. Hay que borrarlo, crearlo otra vez y ejecutar `kubectl rollout restart deployment/back`.
- **MySQL solo usa su contraseña al crear la base.** Si cambias `DB_PASSWORD` después, el back usará la nueva y MySQL seguirá esperando la anterior.

### Todo junto: qué pasa cuando inicias sesión

1. Abres `localhost:8080`. `port-forward` lleva la petición al pod `front`.
2. Nginx devuelve `login.html`.
3. Pulsas el botón y el JavaScript envía tus datos a `/api/login`.
4. Nginx ve que empieza por `/api/` y lo reenvía a `http://back:5000`.
5. El Service `back` lo entrega al pod de Flask.
6. Flask se conecta a `db`, con la contraseña del Secret.
7. El Service `db` lleva a MySQL, que lee los datos del disco (PVC).
8. La respuesta vuelve por el mismo camino.

---

## Parte 4. Hacerlo solo

### Receta para cualquier app

1. **Separa las partes.** Cada una que pueda correr sola será un Deployment.
2. **Consigue una imagen para cada una**: escribe un Dockerfile o usa una oficial.
3. **Haz llegar las imágenes al clúster**: `minikube image load` o un registro.
4. **Crea los Secrets y ConfigMaps.** Contraseñas a Secret, lo demás a ConfigMap.
5. **Escribe un Deployment y un Service por parte.** Añade un PVC si guarda datos.
6. **Conecta las partes por el nombre del Service**, nunca por IP.
7. **Aplica y revisa**: `kubectl apply -f k8s/` y `kubectl get pods`.

### Plantilla

Cambia `mi-app`, la imagen y el puerto:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: mi-app
spec:
  replicas: 1              # cuántos pods quieres
  selector:
    matchLabels:
      app: mi-app          # qué pods son suyos...
  template:                # de aquí hacia abajo se describe el pod
    metadata:
      labels:
        app: mi-app        # ...los que llevan esta etiqueta
    spec:
      containers:
        - name: mi-app
          image: mi-imagen:1.0
          ports:
            - containerPort: 5000
---
apiVersion: v1
kind: Service
metadata:
  name: mi-app             # nombre que usarán los demás pods
spec:
  selector:
    app: mi-app            # a qué pods lleva
  ports:
    - port: 5000
```

### Comandos del día a día

| Quiero | Comando |
|---|---|
| Encender o apagar el clúster | `minikube start` / `minikube stop` |
| Ver los pods | `kubectl get pods` |
| Saber por qué un pod no arranca | `kubectl describe pod -l app=back` (mira `Events`, al final) |
| Ver qué imprime la app | `kubectl logs deployment/back` |
| Entrar en un pod | `kubectl exec -it deployment/back -- bash` |
| Abrir la app | `kubectl port-forward service/front 8080:80` |

Tras apagar y encender el clúster, los pods vuelven solos. Solo tienes que repetir el `port-forward`.

`kubectl delete -f k8s/` borra todo lo que crean los YAML, **incluido el disco con los datos**.

### Errores comunes

| Ves esto | Suele significar |
|---|---|
| `connection to the server localhost:8080 was refused` | El clúster está apagado: `minikube start` |
| `ErrImageNeverPull` | Falta cargar la imagen, o la versión no coincide con el YAML |
| `ImagePullBackOff` | No puede descargar la imagen: nombre mal escrito o sin acceso |
| `CreateContainerConfigError` | Falta un Secret o un ConfigMap |
| `CrashLoopBackOff` | La app arranca y se cae: mira `kubectl logs` |
| `Running` pero `0/1` | Arrancó, pero todavía no está listo |

### Ejercicios

Hazlos en orden, mirando `kubectl get pods` después de cada uno. Si tienes abierto el `port-forward`, puede cortarse; vuelve a lanzarlo al terminar.

**1. Tira el contenedor.** El nombre del pod no cambia y `RESTARTS` sube.

```bash
kubectl exec deployment/front -- nginx -s stop
```

**2. Borra el pod.** Aparece otro con un nombre distinto.

```bash
kubectl delete pod -l app=front
```

**3. Pide 3 copias y vuelve a lo que dice el YAML.** Al aplicar, sobran dos pods y Kubernetes los quita.

```bash
kubectl scale deployment/front --replicas=3
kubectl apply -f k8s/front.yaml
```

**4. Publica una versión que no existe.** El pod nuevo falla, pero el anterior sigue atendiendo. Luego arréglalo con el YAML.

```bash
kubectl set image deployment/front nginx=noreste-front:9.9
kubectl apply -f k8s/front.yaml
```

**5. Sin ayuda.** Cambia un texto de `templates/login.html` y publícalo como `noreste-front:1.2`. Si lo consigues, ya sabes desplegar un cambio.
