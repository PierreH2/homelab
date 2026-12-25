# Déployer les applications

## 1. Préparer le stockage Ubuntu

Sur **chaque nœud qui utilisera Longhorn**, et avant son installation :

```bash
sudo apt-get update
sudo apt-get install -y open-iscsi nfs-common
sudo modprobe iscsi_tcp
sudo systemctl enable --now iscsid
sudo mkdir -p /var/lib/longhorn
sudo chmod 700 /var/lib/longhorn
findmnt -T /var/lib/longhorn -o TARGET,SOURCE,FSTYPE,AVAIL
df -h /var/lib/longhorn
```

[prérequis Longhorn](https://longhorn.io/docs/archives/1.10.1/deploy/install/).
Le client NFS est nécessaire pour les volumes Longhorn RWX.

*La StorageClass utilise `Retain` : supprimer un PVC ne supprime pas automatiquement son PV ni ses
données ; leur nettoyage et leur récupération restent manuels.

## 2. Installer Longhorn via Argo CD

```bash
kubectl apply -f apps/longhorn/application.yaml
kubectl -n argocd get application longhorn -w
```

L'application utilise le diff côté serveur (Argo CD 2.10 ou plus récent) pour
éviter les erreurs de schéma du diff structuré tout en conservant le server-side apply.

Attendre que l'application soit `Synced` et `Healthy`, puis vérifier :

```bash
kubectl -n longhorn-system get pods
kubectl get storageclass longhorn
kubectl -n longhorn-system get nodes.longhorn.io
```

Attendre que les composants CSI soient prêts et que le nœud Longhorn soit
`Ready` et `Schedulable` avant de continuer. Si une autre StorageClass est déjà
par défaut, retirer son annotation par défaut : les charts qui ne spécifient
pas de classe doivent utiliser `longhorn`. Les PVC explicitement configurés
utilisent `longhorn` indépendamment de ce choix.

Pour accéder à l'interface sans l'exposer publiquement :

```bash
kubectl -n longhorn-system port-forward svc/longhorn-frontend 8081:80
```

Ouvrir <http://localhost:8081>. L'interface n'a pas d'authentification intégrée :
ne pas l'exposer sur Internet sans protection.

## 3. Préparer Cloudflare et les secrets

Dans Cloudflare, déléguer la zone `piron.dev` aux serveurs DNS Cloudflare et
créer un **API Token** limité à cette zone avec les permissions `Zone / DNS /
Edit` et `Zone / Zone / Read`. cert-manager utilise son solveur Cloudflare
intégré pour le challenge DNS-01 : aucun webhook OVH n'est nécessaire.

Créer les namespaces nécessaires aux secrets avant les applications :

```bash
for ns in cert-manager envoy-gateway-system authentik github-runners grafana oauth2-proxy; do
  kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f -
done
```

Le secret existant doit s'appeler `cloudflare-api-token` dans le namespace
`cert-manager` et contenir la clé `api-token`. Vérifier sa présence et sa clé,
sans afficher le jeton :

```bash
kubectl -n cert-manager get secret cloudflare-api-token \
  -o go-template='{{if index .data "api-token"}}Clé api-token présente{{else}}Clé api-token absente{{end}}{{"\n"}}'
```

### DNS dynamique Cloudflare

L'application Argo CD `cloudflare-ddns` exécute toutes les trois minutes
[favonia/cloudflare-ddns](https://github.com/favonia/cloudflare-ddns) dans un
CronJob du namespace `cert-manager`, avec ce même secret. En mode `@once`,
l'outil détecte l'IPv4 publique, compare les enregistrements à l'état Cloudflare
et termine en erreur si la mise à jour échoue. Si la détection de l'IP échoue,
les enregistrements existants sont conservés. Avec un seul enregistrement
existant, son proxy et son TTL sont préservés. Si plusieurs enregistrements
obsolètes ont des propriétés différentes, l'outil peut utiliser des valeurs
par défaut pour résoudre l'ambiguïté.

L'outil gère les enregistrements **A** `piron.dev`, `*.piron.dev`,
`argocd.piron.dev`, `authentik.piron.dev`, `dashboard.piron.dev`,
`grafana.piron.dev`, `plex.piron.dev`, `prometheus.piron.dev` et
`registry.piron.dev`. Il peut en créer si nécessaire et supprimer des
enregistrements A de ces noms devenus obsolètes. Les nouveaux enregistrements
sont créés en mode DNS only par défaut. Vérifier ces noms avant l'activation ;
ne pas partager leur gestion avec un autre updater.

Avant le déploiement :

- Vérifier les enregistrements Cloudflare des noms ci-dessus, notamment les
  éventuels CNAME incompatibles avec un A de même nom ; le token doit avoir
  les permissions indiquées ci-dessus.
- Vérifier que l'IPv4 de sortie des pods est bien celle à utiliser pour joindre
  le homelab depuis Internet (attention aux VPN, CGNAT et proxys sortants).
- Autoriser les connexions HTTPS sortantes vers `api.cloudflare.com`,
  `www.cloudflare.com` et `connectivity.cloudflareclient.com`. L'outil utilise
  ces endpoints Cloudflare comme alternatives pour détecter l'IP.

Les autres noms et les enregistrements AAAA ne sont pas mis à jour.
`nas.lab.local` reste local et n'est pas publié sur Cloudflare. Ajouter les
futurs noms publics à `IP4_DOMAINS` dans
`apps/cloudflare-ddns/deploy/cronjob.yaml`. Ne pas enregistrer le jeton dans Git.

Après publication des manifests sur la branche `main`, déployer et vérifier :

```bash
kubectl apply -f apps/cloudflare-ddns/application.yaml
kubectl -n argocd get application cloudflare-ddns
kubectl -n cert-manager get cronjob cloudflare-ddns
kubectl -n cert-manager create job --from=cronjob/cloudflare-ddns cloudflare-ddns-manual
kubectl -n cert-manager wait --for=condition=complete job/cloudflare-ddns-manual --timeout=180s
kubectl -n cert-manager logs job/cloudflare-ddns-manual
```

Le nom du job manuel doit être unique ; supprimer ce job après diagnostic avant
de réutiliser le même nom. L'application parente `homelab-apps` découvre aussi
automatiquement cette application après synchronisation de `main`.

Attention : le secret GitHub existant et le RunnerDeployment indiquent
actuellement le namespace `actions`, alors que le contrôleur est installé dans
`github-runners`. Adapter les namespaces et la configuration du contrôleur
avant d'activer les runners ; leur RBAC existant accorde `cluster-admin`.

Configurer sur le routeur la redirection TCP 80/443 vers l'IP MetalLB d'Envoy.
Le dépôt utilise actuellement la plage LAN `192.168.1.240-192.168.1.245` et
l'adresse `192.168.1.241` : les adapter à votre réseau avant déploiement.
Pour le premier diagnostic, utiliser le mode DNS only de Cloudflare.

## 4. Déployer l'infrastructure et les applications

Déployer d'abord cert-manager et MetalLB :

```bash
kubectl apply -f apps/cert-manager/application.yaml
kubectl apply -f apps/metallb/application.yaml
kubectl -n argocd get applications
```

Attendre leur synchronisation, puis vérifier le certificat et ses éventuelles
erreurs DNS :

```bash
kubectl get clusterissuer letsencrypt-cloudflare-prod
kubectl -n envoy-gateway-system get certificate wildcard-piron-tech
kubectl -n envoy-gateway-system describe certificate wildcard-piron-tech
kubectl -n envoy-gateway-system get orders,challenges
```

### Mise à niveau de cert-manager depuis 1.14

La version configurée 1.15.5 est une étape intermédiaire, pas le correctif du
nettoyage DNS Cloudflare. Elle est en fin de vie et n'est pas prise en charge
sur Kubernetes 1.37. Avant la mise à niveau, sauvegarder les ressources
cert-manager selon le [guide officiel](https://cert-manager.io/docs/devops-tips/backup/).
Publier ce changement sur `main`, synchroniser l'application et vérifier son
état ainsi que ses déploiements :

```bash
kubectl -n argocd get application cert-manager
kubectl -n cert-manager rollout status deployment/cert-manager
kubectl -n cert-manager rollout status deployment/cert-manager-webhook
kubectl -n cert-manager rollout status deployment/cert-manager-cainjector
```

Ne pas rester sur cette version : poursuivre ensuite une version mineure à la
fois, avec la dernière version corrective disponible et les vérifications
ci-dessus après chaque étape, jusqu'à une version compatible et prise en charge.
Le correctif Cloudflare est présent à partir de 1.16.4 ; les versions
intermédiaires ne sont pas nécessairement prises en charge sur Kubernetes 1.37.
Consulter les [instructions de mise à niveau](https://cert-manager.io/docs/installation/upgrade/)
et les notes de chaque version avant de continuer. Ne pas supprimer les CRD.

Attendre `Ready=True` pour le ClusterIssuer et le certificat. Installer ensuite
Envoy Gateway et attendre sa synchronisation :

Sur RKE2 1.37, les CRD Gateway API sont gérées par `rke2-gateway-api-crd` ;
Envoy installe uniquement ses propres CRD. Le pruning automatique de son
application est temporairement désactivé pendant cette transition afin de ne
pas supprimer les CRD existantes. Vérifier les ressources devenues orphelines
avant de le réactiver. La compatibilité d'Envoy Gateway 1.10 avec Gateway API
1.7 n'est pas explicitement indiquée dans la matrice officielle.

```bash
kubectl apply -f apps/envoy-gateway-system/application.yaml
kubectl -n argocd get application envoy-gateway -w
```

Enfin déployer toutes les applications, y compris `argocd-config` :

```bash
kubectl apply -f central-argocd/central-application.yaml
kubectl -n argocd get applications
kubectl get pods,pvc -A
```

Attendre `Synced` / `Healthy`, puis diagnostiquer les éventuelles erreurs avec
`kubectl -n <namespace> describe pod <pod>` et
`kubectl -n <namespace> describe pvc <pvc>`. Certaines intégrations nécessitent
encore une configuration manuelle (comptes, OAuth, registre et runners) :
elles ne deviennent pas opérationnelles uniquement en créant les applications.
La règle Kyverno présente dans `kyverno/yaml` est ignorée par `.argoignore` ;
ne pas supposer que la réécriture des images vers Harbor est active.

## 5. Volumes et contenu initial

Les PVC applicatifs utilisent Longhorn, dont PostgreSQL Authentik, Grafana,
Harbor (registre, base, journaux, Redis, Trivy), Prometheus et Alertmanager.
Plex dispose de deux PVC distincts : `plex-config` (20 Gio) et `plex-media`
(100 Gio). Apache utilise `apache-content` (10 Gio). Ajuster ces tailles et
celles des autres applications dans leurs manifests/values **avant** le premier
déploiement, selon l'espace disponible. Après création, Kubernetes permet
l'agrandissement des PVC Longhorn mais pas leur réduction.

Les nouveaux volumes Plex et Apache sont vides. Charger les médias dans `/media`
du pod Plex, par exemple :

```bash
kubectl -n plex get pods
kubectl -n plex cp ./mes-medias/. <pod-plex>:/media
```

Le chart officiel utilise l'image `plexinc/pms-docker`. Pour associer ce nouveau
serveur à un compte Plex, accéder à l'interface localement après son démarrage :

```bash
kubectl -n plex port-forward svc/plex-plex-media-server 32400:32400
```

Ouvrir <http://127.0.0.1:32400/web> sur la machine exécutant cette commande,
se connecter et suivre l'assistant Plex. Le token `PLEX_CLAIM`, qui expire
rapidement, n'est pas stocké dans le dépôt. Ajouter ensuite `/media` comme
emplacement de bibliothèque dans Plex.

Apache monte son contenu en lecture seule. Pour le remplir, monter temporairement
le même PVC en écriture sur ce cluster mono-nœud :

```bash
kubectl -n http-server run content-writer --image=busybox:1.36 --restart=Never \
  --overrides='{"spec":{"containers":[{"name":"content-writer","image":"busybox:1.36","command":["sleep","3600"],"volumeMounts":[{"name":"content","mountPath":"/content"}]}],"volumes":[{"name":"content","persistentVolumeClaim":{"claimName":"apache-content"}}]}}'
kubectl -n http-server wait --for=condition=Ready pod/content-writer --timeout=120s
kubectl -n http-server cp ./site/. content-writer:/content
kubectl -n http-server delete pod content-writer
```

Adapter les chemins locaux et vérifier les droits de lecture du contenu. Les
PVC `ReadWriteOnce` ne sont pas des volumes multi-nœuds : sur un futur cluster
multi-nœud, planifier le pod temporaire sur le même nœud que son consommateur
ou arrêter ce dernier avant la copie.
