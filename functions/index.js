const { onDocumentCreated } = require("firebase-functions/v2/firestore");
const { defineSecret } = require("firebase-functions/params");
const admin = require("firebase-admin");

admin.initializeApp();

// API anahtarı kodda durmaz: `firebase functions:secrets:set ANTHROPIC_API_KEY`
const ANTHROPIC_KEY = defineSecret("ANTHROPIC_API_KEY");

const PROMPT =
  "Bu görüntü bir ev odasındaki güvenlik kamerasından. Görüneni 1-2 cümleyle " +
  "tarafsız anlat: kaç kişi var (çocuk/yetişkin), ne yapıyorlar, bir eşya " +
  "düşmüş, kırılmış ya da yerinden oynamış gibi görünüyor mu. Tek bir kareden " +
  "niyet anlaşılamaz: kazara mı kasten mi diye tahmin yürütme, suçlama yapma, " +
  "sadece görüleni yaz. Emin değilsen 'emin olunamıyor' de.";

async function describePhoto(photoB64) {
  const res = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "x-api-key": ANTHROPIC_KEY.value(),
      "anthropic-version": "2023-06-01",
    },
    body: JSON.stringify({
      model: "claude-sonnet-5-5",
      max_tokens: 200,
      messages: [
        {
          role: "user",
          content: [
            {
              type: "image",
              source: { type: "base64", media_type: "image/jpeg", data: photoB64 },
            },
            { type: "text", text: PROMPT },
          ],
        },
      ],
    }),
  });
  if (!res.ok) throw new Error(`AI isteği başarısız: ${res.status}`);
  const j = await res.json();
  return j.content
    .filter((c) => c.type === "text")
    .map((c) => c.text)
    .join(" ")
    .trim();
}

exports.onEvent = onDocumentCreated(
  {
    document: "rooms/{room}/events/{id}",
    secrets: [ANTHROPIC_KEY],
    region: "europe-west1",
  },
  async (event) => {
    const snap = event.data;
    if (!snap) return;
    const d = snap.data();
    const room = event.params.room;

    // 1) Fotoğraflı hareket/karşılama olaylarında kısa tarafsız açıklama
    let ai = null;
    if (d.photo && ["hareket", "karşılama"].includes(d.type)) {
      try {
        ai = await describePhoto(d.photo);
        if (ai) await snap.ref.update({ ai });
      } catch (e) {
        console.error(e);
      }
    }

    // 2) Panel telefonlarına bildirim (uygulama kapalıyken de gelir)
    const tokensSnap = await admin
      .firestore()
      .collection(`rooms/${room}/tokens`)
      .get();
    const tokens = tokensSnap.docs.map((t) => t.id);
    if (!tokens.length) return;

    const resp = await admin.messaging().sendEachForMulticast({
      tokens,
      notification: {
        title: `Oda Guard: ${d.type}`,
        body: ai ? `${d.text}\n${ai}` : d.text,
      },
      android: { priority: "high" },
    });

    // Geçersiz token'ları temizle
    await Promise.all(
      resp.responses.map((r, i) =>
        r.success ? null : tokensSnap.docs[i].ref.delete()
      )
    );
  }
);
