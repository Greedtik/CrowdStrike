# CrowdStrike Falcon Sensor — สคริปต์ติดตั้งและถอนการติดตั้งอัตโนมัติสำหรับ Linux

สคริปต์ Bash (`install-falcon.sh`) สำหรับ **ติดตั้ง (Install)** และ **ถอนการติดตั้ง (Uninstall)** CrowdStrike Falcon Sensor บนเครื่อง Linux โดยดึงไฟล์แพ็กเกจจาก **GitHub Releases** มาติดตั้งแบบ Zero-footprint ไม่ทิ้งไฟล์ติดตั้งไว้บนดิสก์

---

## จุดเด่นและความสามารถหลัก

- **รองรับทั้งโหมด Interactive และ Non-Interactive**: มีเมนูให้เลือก **Install / Uninstall / Exit** พร้อมถามกรอกข้อมูลทีละขั้นตอน หรือส่งค่าผ่านตัวแปร Environment เพื่อรันอัตโนมัติได้
- **ตรวจจับ OS และสถาปัตยกรรม CPU อัตโนมัติ**: เลือกไฟล์ `.deb` หรือ `.rpm` ให้ตรงกับ Distro และ CPU (`x86_64`/`amd64`, `aarch64`/`arm64`) ของเครื่องปลายทาง
- **Zero-Footprint บนดิสก์**: ดาวน์โหลดแพ็กเกจชั่วคราวลง RAM (`/dev/shm`) ติดตั้ง และลบทิ้งทันทีผ่าน `trap cleanup EXIT` (หาก `/dev/shm` มีพื้นที่ว่างน้อยกว่า `150 MB` จะสลับไปใช้ `/tmp` อัตโนมัติ)
- **ป้องกันการติดตั้งซ้ำ (Idempotency Check)**: ตรวจสอบก่อนว่า `falcon-sensor` กำลังทำงานอยู่หรือไม่ หากติดตั้งไว้แล้วจะถามยืนยันก่อนติดตั้งทับ
- **ตรวจสอบความถูกต้องของข้อมูลและไฟล์**:
  - ตรวจสอบรูปแบบ **CID** (`Hex 32 ตัว + '-' + Hex 2 ตัว`) ตั้งแต่ก่อนเริ่มดาวน์โหลด
  - ตรวจสอบ **SHA-256 Checksum** อัตโนมัติ หากมีการแนบไฟล์ `SHA256SUMS` (หรือ `.sha256`) ไว้ใน Release
- **รองรับ HTTP Proxy**: สามารถระบุ Proxy Host และ Port (`--aph` / `--app`) ระหว่างติดตั้งได้
- **ตรวจสอบผลหลังดำเนินการ**:
  - **Install**: แสดงผล `systemctl status falcon-sensor` และรอตรวจสอบสถานะการเชื่อมต่อ **`ESTAB`** พอร์ต `443` ไปยัง CrowdStrike Cloud (สูงสุด 30 วินาที)
  - **Uninstall**: รองรับการกรอก **Maintenance Token** (กรณีเปิด Uninstall Protection) หยุด service ถอนแพ็กเกจ และยืนยันว่าไม่มี process ค้างอยู่

---

## ระบบปฏิบัติการที่รองรับ

| ระบบปฏิบัติการ (Distribution) | รูปแบบแพ็กเกจ | ตัวจัดการแพ็กเกจ |
| :--- | :--- | :--- |
| Ubuntu / Debian | `.deb` | `dpkg` / `apt-get` |
| RHEL / CentOS / Rocky / AlmaLinux / Oracle Linux / Amazon Linux / Fedora | `.rpm` | `dnf` / `yum` |
| SLES / openSUSE | `.rpm` | `zypper` |

---

## สิ่งที่ต้องเตรียมก่อนใช้งาน

1. **สิทธิ์ `root` หรือ `sudo`** บนเครื่อง Linux ปลายทาง
2. **ติดตั้ง `curl`** บนเครื่องปลายทางเรียบร้อยแล้ว
3. **เปิด Outbound HTTPS (TCP 443)** ไปยัง:
   - `github.com`, `api.github.com`, `objects.githubusercontent.com` (สำหรับดึงสคริปต์และแพ็กเกจ)
   - CrowdStrike Cloud (เช่น `ts01-gyr-maverick.cloudsink.net:443`)
4. **อัปโหลดไฟล์แพ็กเกจขึ้น GitHub Releases**: นำไฟล์ `.rpm` / `.deb` (และไฟล์ `SHA256SUMS` ถ้ามี) ไปวางไว้ในเมนู **Releases** ของ Repo `Greedtik/CrowdStrike-Linux`
5. **ข้อมูลจากทีม Endpoint Security (INETMS)**:
   - **CID** (Customer ID with Checksum) — จำเป็นสำหรับการติดตั้ง
   - **Provisioning Token** — ใส่เพิ่มเติมหากนโยบายองค์กรกำหนด
   - **Maintenance Token** — จำเป็นสำหรับการถอนการติดตั้งกรณีเปิด Uninstall Protection ไว้

---

## วิธีใช้งาน

### 1. โหมด Interactive (แนะนำ)

สคริปต์จะแสดงเมนูให้เลือก **Install** หรือ **Uninstall** พร้อมช่องให้กรอก **CID**, **Provisioning Token**, **Proxy** (ถ้ามี) หรือ **Maintenance Token**:

* **กรณี Private Repository (ใช้ Fine-grained GitHub PAT สิทธิ์ Read-only):**
  ```bash
  curl -fsSL -H "Authorization: Bearer <GITHUB_PAT>" \
    https://raw.githubusercontent.com/Greedtik/CrowdStrike-Linux/main/install-falcon.sh \
    | sudo GITHUB_PAT="<GITHUB_PAT>" bash
  ```

* **กรณี Public Repository:**
  ```bash
  curl -fsSL https://raw.githubusercontent.com/Greedtik/CrowdStrike-Linux/main/install-falcon.sh \
    | sudo bash
  ```

### 2. โหมด Non-Interactive (สำหรับสคริปต์อัตโนมัติ / Cloud-Init)

ส่งค่าผ่าน Environment Variable เพื่อข้ามการถามตอบ:

* **ติดตั้ง (Install):**
  ```bash
  curl -fsSL -H "Authorization: Bearer <GITHUB_PAT>" \
    https://raw.githubusercontent.com/Greedtik/CrowdStrike-Linux/main/install-falcon.sh \
    | sudo GITHUB_PAT="<GITHUB_PAT>" ACTION="install" CID="<YOUR_CID>" TOKEN="<YOUR_TOKEN>" bash
  ```

* **ถอนการติดตั้ง (Uninstall):**
  ```bash
  curl -fsSL -H "Authorization: Bearer <GITHUB_PAT>" \
    https://raw.githubusercontent.com/Greedtik/CrowdStrike-Linux/main/install-falcon.sh \
    | sudo GITHUB_PAT="<GITHUB_PAT>" ACTION="uninstall" MAINT_TOKEN="<MAINTENANCE_TOKEN>" bash
  ```

* **โหมดทดสอบจำลอง (Dry Run — ไม่แก้ไขระบบจริง):**
  ```bash
  curl -fsSL https://raw.githubusercontent.com/Greedtik/CrowdStrike-Linux/main/install-falcon.sh \
    | DRY_RUN=1 bash
  ```

---

## ตารางตัวแปร Environment Variables

| ตัวแปร | ค่าเริ่มต้น | คำอธิบาย |
| :--- | :--- | :--- |
| `REPO` | `Greedtik/CrowdStrike-Linux` | ชื่อ GitHub Repository (`owner/repo`) ที่เก็บ Release |
| `RELEASE_TAG` | `latest` | เวอร์ชัน Release ที่ต้องการ (เช่น `v6.57.0`) หรือ `latest` |
| `GITHUB_PAT` | *(ว่าง)* | GitHub Personal Access Token สำหรับดึงไฟล์จาก Private Repo |
| `ACTION` | *(Interactive)* | ระบุ `install` หรือ `uninstall` (หรือใช้ flag `--install` / `--uninstall`) |
| `CID` | *(ถามกรอก)* | CrowdStrike Customer ID รูปแบบ `32-hex-2-hex` |
| `TOKEN` | *(ไม่บังคับ)* | CrowdStrike Provisioning Token |
| `MAINT_TOKEN` | *(ไม่บังคับ)* | Maintenance Token สำหรับปลดล็อกตอนถอนการติดตั้ง |
| `PROXY_HOST` | *(ไม่บังคับ)* | IP หรือ Hostname ของ Proxy (`--aph`) |
| `PROXY_PORT` | *(ไม่บังคับ)* | พอร์ตของ Proxy (`--app`) |
| `FORCE_REINSTALL` | `0` | ตั้งเป็น `1` เพื่อติดตั้งทับเครื่องที่มี Agent ทำงานอยู่โดยไม่ถามยืนยัน |
| `DRY_RUN` | `0` | ตั้งเป็น `1` เพื่อทดสอบการทำงานของสคริปต์โดยไม่ติดตั้ง/ถอนการติดตั้งจริง |

---

## การตรวจสอบหลังติดตั้งและการแก้ไขปัญหา

หลังติดตั้งเสร็จ สคริปต์จะตรวจสอบให้อัตโนมัติ 2 ส่วน:
1. **Service Status**: สถานะของ `falcon-sensor.service` ต้องเป็น `active (running)`
2. **Cloud Connection (Port 443)**: สถานะการเชื่อมต่อต้องขึ้นเป็น **`ESTAB`** (ใน `ss`) หรือ **`ESTABLISHED`** (ใน `netstat`) เนื่องจาก Falcon Sensor เป็นฝ่ายเชื่อมต่อขาออกไปยัง Cloud จึงจะไม่ขึ้นสถานะ `LISTEN`

หากไม่พบสถานะ `ESTAB` ภายใน 30 วินาที:
- ตรวจสอบ Firewall / Security Group ขาออกสำหรับพอร์ต **TCP 443**
- ตรวจสอบ log การเชื่อมต่อของ Sensor ด้วยคำสั่ง:
  ```bash
  sudo systemctl status falcon-sensor --no-pager -n 20
  ```

---

## ข้อแนะนำด้านความปลอดภัย

- **ควรตั้งค่า Repository เป็น Private** เมื่อนำไฟล์ติดตั้ง CrowdStrike Falcon Sensor ซึ่งเป็นซอฟต์แวร์ลิขสิทธิ์ขององค์กรมาใช้งาน
- **ห้ามบันทึก (Commit)** ค่า `CID`, `Provisioning Token`, `Maintenance Token` หรือ `GITHUB_PAT` ลงในไฟล์โค้ดหรือประวัติ Git
- แนะนำให้ใช้ **Fine-grained PAT** ที่กำหนดสิทธิ์เฉพาะ **Contents: Read-only** ของ Repo นี้เท่านั้น และตั้งวันหมดอายุตามรอบการใช้งาน