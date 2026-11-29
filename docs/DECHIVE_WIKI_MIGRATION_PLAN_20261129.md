# DECHIVE.WIKI 이전 계획 (AWS → 맥 + Vercel)

작성: 2026-11-29 아침 · 목표: AWS 월 $25~30 → $0, 위키를 이디스(자비스) 안에서 운영

## 끝난 것 ✅
- AWS 전체 조회, S3 백업 두 버킷을 맥으로 받음 (`~/.jarvis-lab/wiki-migration`)
- 맥에 위키 DB 복원: 글 11편, 이미지 12장, 초안 12개, 회원 1명
- 맥 편집실 실행: https://localhost:43122/studio (DECHIVE 로그인 확인 완료)
- DB, 편집실, HTTPS 연결이 맥 로그인 때 자동 실행
- Vercel용 공개 사이트 (`~/Desktop/dechive-wiki-site`)
  - 라이브 사이트와 20개 페이지, 10개 이미지가 동일
  - 회원/북마크 기능은 뺌 (회원 1명)
- 자비스 WIKI 방 (빌드 191): 지식 지도 그래프, 점 선택, 다음 주제, 편집실 바로가기

## 남은 것 (순서대로)

### 1. Vercel 미리보기 ✅ (11/29 저녁)
- [x] GitHub 비공개 저장소 Aprasaks/dechive-wiki-site
- [x] Vercel 프로젝트 연결: https://dechive-wiki-site.vercel.app
- [x] 라이브 dechive.wiki와 비교: 페이지 20개, 이미지 10장 모두 동일
- [ ] ★ DECHIVE가 폰으로 임시 주소 둘러보기

### 2. 발행 → 배포 자동화 ✅ (빌드 195)
- [x] 2분마다 맥 DB 확인 (JarvisWikiPublisher)
- [x] 바뀌면 content/만 커밋 → push → Vercel 자동 배포 (약 23초) → 새 리비전이 뜨는지 확인 → 음성과 폰 알림
- [x] WIKI 방 상단에 배포 상태와 마지막 배포 시각, 실패하면 폰 알림 (같은 오류는 한 번만)
- [x] 실제 첫 발행으로 끝까지 확인: Pliny the Younger (11/29 21:48 발행 → 21:49 dechive.wiki 반영, 약 40초)

### 3. 백업 (AWS 삭제 전 필수)
- [ ] 매일 새벽 맥에 DB 백업 (최근 14일 보관)
- [ ] 맥 밖 사본: 암호화한 뒤 비공개 저장소나 iCloud에 보관
- [ ] 복원 테스트 1회

### 4. 도메인 전환 ✅ (11/29 21:20)
- [x] 전환 전 DNS 기록 저장: ~/.jarvis-lab/wiki-migration/dns/
- [x] dechive.wiki, www.dechive.wiki → Vercel (CloudFront ALIAS/CNAME 삭제, www CNAME 추가), TLS 인증서 발급 확인
- [x] 홈, 검색, 분야, 글, 이미지, robots 정상, 캐러셀이 읽는 글 링크와 이미지 주소 그대로
- [x] 자비스 배포 확인 주소 → https://dechive.wiki (빌드 196)
- 되돌리기: Vercel DNS에서 apex ALIAS와 www CNAME을 d1eu1n2j5v1khk.cloudfront.net 으로 다시 만들면 됨 (AWS는 아직 켜져 있음)

### 5. AWS 삭제 ★ (되돌릴 수 없음, 확인받고 진행)
- [ ] 삭제 전 AWS 편집실 초안이 맥과 같은지 비교 (11/28 이후 AWS에서 고친 초안이 있는지)
- [ ] 며칠 지켜본 뒤 진행
- [ ] 삭제 대상
  - EC2 1대와 디스크, 고정 IP
  - CloudFront
  - S3 버킷 2개
  - CloudFormation 스택 3개
  - 예산 알림 정리
- [ ] 다음 달 청구서 $0 확인
- [ ] 노출된 편집실 비밀값 2개 교체

### 6. WIKI 방 키우기
- [ ] 다음 주제 "이걸로 쓰기" → 01:00 Codex 야간 집필
- [ ] 02:30 Claude 팩트체크 (문장마다 출처 대조)
- [ ] 폰 승인 탭에 "위키 글" 카드 → 승인하면 발행과 배포
- [ ] 편집실을 자비스 안에 넣기 (지금은 브라우저로 열림)
- [ ] 새 글이 그래프에 점으로 생기는 애니메이션
- [ ] (선택) 공개 사이트에 Knowledge Map 페이지

## 편집실 관리 (11/29 저녁 정함)
- 일상 운영(켜짐·배포·알림·백업): 이디스가 자동으로
- 편집실 코드 수정: Claude Code만 (Codex는 리뷰만)
- 글: DECHIVE 주제·최종 승인 / Codex 초안 / Claude 출처 대조·캐러셀
- 편집실 원본: GitHub Aprasaks/dechive-wiki `main` (1fc78f0 = 실제로 돌고 있는 편집실)
- 다시 빌드: `bash tools/wiki/build-studio.sh` (실패하면 이전 빌드로 자동 복귀)
- 보안: Next.js 16.4.6 적용 완료. happy-dom(high)은 Payload를 내려야 해서 보류(맥 로컬 전용이라 위험 낮음), Payload 업데이트 때 함께 정리
- AWS 시절 편집실 빌드는 `~/.jarvis-lab/wiki/studio-aws-14f7959`에 되돌리기용으로 보관

## 이디스 편집실 계정 (11/29)
- 편집실 계정 eidis@dechive.wiki (editor), 비밀번호는 키체인 dev.dechive.eidis.wiki.studio에만 있음
- `python3 -I tools/wiki/eidis_studio.py <초안폴더>`: 등록 → 이미지 → 출처·주장 → 운영자 검토(AI 보조 명시) → 증거 서명까지 하고 멈춤
- `--publish`: 승인 → 발행 (DECHIVE 승인 후에만)
- 초안 폴더: ~/.jarvis-lab/wiki/drafts/<slug>/ (article.md, package.json, 이미지, state.json)
- 편집자는 자기 초안만 보이므로 이디스가 올린 글은 DECHIVE 편집실 목록에 안 보임
- 다음: 폰 승인 탭에 "위키 글" 카드 → 승인 탭이 --publish 실행

## 나중 순위
- letter.dechive.app 주 1회 AI 소식 레터
- dechive.dev Update 재가동 (레터와 소재 공유 검토)
- 유튜브

★ = DECHIVE가 직접 하거나 확인해야 하는 단계
