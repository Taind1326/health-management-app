
import 'dotenv/config';
import express from 'express';
import multer from 'multer';
import { GoogleGenAI } from '@google/genai';
import { validateAnalysisData } from './nutrition_validation.js';

const app = express();
const port = Number(process.env.PORT || 3000);

// ======================================================
// 1. KIỂM TRA CẤU HÌNH GEMINI
// ======================================================

if (!process.env.GEMINI_API_KEY) {
  console.error('Chưa cấu hình GEMINI_API_KEY trong file .env');
  process.exit(1);
}

const ai = new GoogleGenAI({
  apiKey: process.env.GEMINI_API_KEY,
});

const GEMINI_MODEL =
  process.env.GEMINI_MODEL || 'gemini-3.5-flash-lite';

// ======================================================
// 2. GIỚI HẠN DỮ LIỆU
// ======================================================

const MAX_FILE_SIZE = 8 * 1024 * 1024;
const MAX_PORTION_GRAMS = 10000;
const MAX_CALORIES = 100000;
const MAX_MACRO_GRAMS = 10000;

const MAX_GEMINI_RETRIES = 2;

const RETRYABLE_STATUSES = new Set([
  408,
  429,
  500,
  502,
  503,
  504,
]);

const RETRYABLE_ERROR_CODES = new Set([
  'ECONNRESET',
  'ETIMEDOUT',
  'EAI_AGAIN',
  'UNAVAILABLE',
  'INTERNAL',
  'DEADLINE_EXCEEDED',
  'RESOURCE_EXHAUSTED',
]);

const NO_FOOD_MESSAGE =
  'Mình chưa nhận diện rõ món ăn trong ảnh. ' +
  'Bạn hãy chụp lại ảnh rõ nét, đủ sáng và đặt món ăn ở giữa khung hình nhé.';

// ======================================================
// 3. KIỂM TRA LỖI GEMINI
// ======================================================

function getErrorStatus(error) {
  const value =
    error?.status ??
    error?.statusCode ??
    error?.response?.status ??
    error?.error?.code;

  const status = Number(value);

  return Number.isFinite(status) ? status : 0;
}

function getErrorCode(error) {
  return String(
    error?.code ??
    error?.error?.status ??
    '',
  ).toUpperCase();
}

function getErrorMessage(error) {
  return String(
    error?.message ??
    error?.error?.message ??
    '',
  );
}

function isPermanentQuotaError(error) {
  const message = getErrorMessage(error);

  return /quota exceeded|quota exhausted|daily limit|per day|billing|free.?tier.*limit|limit:\s*0/i.test(
    message,
  );
}

function isRetryableError(error) {
  const status = getErrorStatus(error);
  const code = getErrorCode(error);

  if (status === 429 && isPermanentQuotaError(error)) {
    return false;
  }

  if (RETRYABLE_STATUSES.has(status)) {
    return true;
  }

  if (RETRYABLE_ERROR_CODES.has(code)) {
    return true;
  }

  return /temporarily unavailable|overloaded|connection reset|timed out|fetch failed|resource exhausted/i.test(
    getErrorMessage(error),
  );
}

function getRetryDelay(error, attempt) {
  const headers =
    error?.headers ??
    error?.response?.headers;

  const retryAfter =
    headers?.get?.('retry-after') ??
    headers?.['retry-after'];

  const seconds = Number(retryAfter);

  if (Number.isFinite(seconds) && seconds > 0) {
    return Math.min(seconds * 1000, 5000);
  }

  // Chờ tăng dần: khoảng 1 giây rồi 2 giây.
  const exponentialDelay = 1000 * (2 ** attempt);
  const randomDelay = Math.floor(Math.random() * 300);

  return exponentialDelay + randomDelay;
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

// ======================================================
// 4. GỌI GEMINI VÀ TỰ ĐỘNG THỬ LẠI
// ======================================================

async function generateGeminiContentWithRetry(payload) {
  for (let attempt = 0; ; attempt++) {
    try {
      return await ai.models.generateContent(payload);
    } catch (error) {
      const status = getErrorStatus(error);

      if (
        attempt >= MAX_GEMINI_RETRIES ||
        !isRetryableError(error)
      ) {
        throw error;
      }

      const delay = getRetryDelay(error, attempt);

      console.warn(
        `Gemini gặp lỗi tạm thời. ` +
        `HTTP ${status || 'không xác định'}. ` +
        `Thử lại lần ${attempt + 1}/${MAX_GEMINI_RETRIES} ` +
        `sau ${delay}ms.`,
      );

      await sleep(delay);
    }
  }
}

// ======================================================
// 5. KIỂM TRA ẢNH
// ======================================================

const allowedMimeTypes = new Set([
  'image/jpeg',
  'image/png',
  'image/webp',
  'image/heic',
  'image/heif',
]);

const mimeByExtension = {
  jpg: 'image/jpeg',
  jpeg: 'image/jpeg',
  png: 'image/png',
  webp: 'image/webp',
  heic: 'image/heic',
  heif: 'image/heif',
};

const upload = multer({
  storage: multer.memoryStorage(),
  limits: {
    fileSize: MAX_FILE_SIZE,
    files: 1,
  },
});

// ======================================================
// 6. CẤU HÌNH CORS
// ======================================================

const configuredOrigins = (process.env.FRONTEND_ORIGINS || '')
  .split(',')
  .map((origin) => origin.trim())
  .filter(Boolean);

app.disable('x-powered-by');

app.use((req, res, next) => {
  const origin = req.get('Origin');

  const isLocalFlutterOrigin = Boolean(
    origin &&
      /^https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin),
  );

  const allowAnyOrigin = configuredOrigins.includes('*');
  const isConfiguredOrigin =
    origin && configuredOrigins.includes(origin);

  if (
    origin &&
    (allowAnyOrigin || isConfiguredOrigin || isLocalFlutterOrigin)
  ) {
    res.setHeader(
      'Access-Control-Allow-Origin',
      allowAnyOrigin ? '*' : origin,
    );

    res.setHeader('Vary', 'Origin');

    res.setHeader(
      'Access-Control-Allow-Methods',
      'GET, POST, OPTIONS',
    );

    res.setHeader(
      'Access-Control-Allow-Headers',
      'Content-Type',
    );
  }

  if (req.method === 'OPTIONS') {
    return res.sendStatus(204);
  }

  next();
});

// ======================================================
// 7. JSON SCHEMA GEMINI
// ======================================================

const schema = {
  type: 'object',
  properties: {
    foods: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          name: {
            type: 'string',
          },
          portion_grams: {
            type: 'number',
          },
          calories_kcal: {
            type: 'number',
          },
          protein_g: {
            type: 'number',
          },
          carbs_g: {
            type: 'number',
          },
          fat_g: {
            type: 'number',
          },
        },
        required: [
          'name',
          'portion_grams',
          'calories_kcal',
          'protein_g',
          'carbs_g',
          'fat_g',
        ],
      },
    },
    note: {
      type: 'string',
    },
  },
  required: ['foods', 'note'],
};

// ======================================================
// 8. HEALTH CHECK
// ======================================================

app.get('/', (req, res) => {
  res.json({
    message: 'Health App Food AI API is running',
  });
});

// ======================================================
// 9. API NHẬN DIỆN MÓN ĂN
// ======================================================

app.post(
  '/analyze-food',
  upload.single('image'),
  async (req, res) => {
    try {
      // Kiểm tra ảnh đầu vào.
      if (!req.file) {
        return res.status(400).json({
          error: 'Vui lòng gửi ảnh món ăn.',
        });
      }

      const extension = req.file.originalname
        .toLowerCase()
        .split('.')
        .pop();

      const mimeType = allowedMimeTypes.has(req.file.mimetype)
        ? req.file.mimetype
        : mimeByExtension[extension];

      if (!mimeType || !allowedMimeTypes.has(mimeType)) {
        return res.status(400).json({
          error:
            'Ảnh không được hỗ trợ. ' +
            'Hãy chọn JPG, PNG, WebP, HEIC hoặc HEIF.',
        });
      }

      // Prompt yêu cầu Gemini trả về tiếng Việt có dấu.
      const prompt = [
        'Bạn là trợ lý ước tính dinh dưỡng từ ảnh món ăn.',
        'Toàn bộ nội dung văn bản phải viết bằng tiếng Việt có dấu.',
        'Ưu tiên tên món ăn bằng tiếng Việt thông dụng.',
        'Nếu không có tên tiếng Việt thông dụng thì có thể giữ tên gốc.',
        'Không được trả lời bằng tiếng Anh trong trường note.',
        'Trả về đúng JSON schema, các giá trị dinh dưỡng phải là number.',
        'Nhận diện từng món ăn nhìn thấy rõ; không tự thêm món không có trong ảnh.',
        'Ước tính khối lượng phần ăn được bằng gram và calo, protein, carbohydrate, chất béo.',
        'Không được bỏ thiếu trường bắt buộc; không dùng null hoặc chuỗi cho trường số.',
        'Mọi giá trị phải hữu hạn và không âm; portion_grams phải lớn hơn 0.',
        `portion_grams không vượt quá ${MAX_PORTION_GRAMS}.`,
        `calories_kcal không vượt quá ${MAX_CALORIES}.`,
        `protein_g, carbs_g và fat_g không vượt quá ${MAX_MACRO_GRAMS}.`,
        'Không khẳng định kết quả chính xác tuyệt đối vì chỉ ước tính từ ảnh.',
        'Nếu ảnh không có món ăn hoặc không thể nhận diện rõ món ăn, trả foods là mảng rỗng.',
        'Nếu foods rỗng, ghi lý do bằng tiếng Việt có dấu trong note.',
      ].join(' ');

      // Gọi Gemini có cơ chế retry.
      const result = await generateGeminiContentWithRetry({
        model: GEMINI_MODEL,
        contents: [
          {
            role: 'user',
            parts: [
              {
                text: prompt,
              },
              {
                inlineData: {
                  mimeType,
                  data: req.file.buffer.toString('base64'),
                },
              },
            ],
          },
        ],
        config: {
          responseMimeType: 'application/json',
          responseJsonSchema: schema,
        },
      });

      // Kiểm tra kết quả Gemini.
      if (!result.text) {
        return res.status(502).json({
          error:
            'AI không trả về kết quả. ' +
            'Bạn vui lòng thử lại sau nhé.',
        });
      }

      // Parse JSON.
      let decoded;

      try {
        decoded = JSON.parse(result.text);
      } catch (error) {
        console.error('JSON Gemini không hợp lệ:', error.message);

        return res.status(502).json({
          error:
            'AI trả về dữ liệu không hợp lệ. ' +
            'Bạn vui lòng thử lại với ảnh khác nhé.',
        });
      }

      // Kiểm tra dữ liệu dinh dưỡng bằng validator.
      let validated;

      try {
        validated = validateAnalysisData(decoded);
      } catch (error) {
        console.error(
          'Dữ liệu Gemini không hợp lệ:',
          error.message,
        );

        return res.status(502).json({
          error:
            'Dữ liệu dinh dưỡng AI trả về không hợp lệ. ' +
            'Vui lòng thử lại với ảnh rõ nét hơn nhé.',
        });
      }

      // Không nhận diện được món:
      // Không dùng note do Gemini trả về vì có thể là tiếng Anh.
      if (validated.foods.length === 0) {
        return res.status(200).json({
          ...validated,
          note: NO_FOOD_MESSAGE,
        });
      }

      return res.status(200).json(validated);
    } catch (error) {
      console.error(
        'Lỗi Gemini:',
        getErrorMessage(error) || 'Không có chi tiết lỗi.',
      );

      const status = getErrorStatus(error);
      const message = getErrorMessage(error);

      // API hết quota thực sự.
      if (status === 429 && isPermanentQuotaError(error)) {
        return res.status(429).json({
          error:
            'Gemini đã hết hạn mức sử dụng API. ' +
            'Vui lòng kiểm tra quota hoặc chờ hạn mức được cấp lại nhé.',
        });
      }

      // Gemini giới hạn số yêu cầu hoặc quá tải.
      if (
        status === 429 ||
        getErrorCode(error) === 'RESOURCE_EXHAUSTED'
      ) {
        return res.status(429).json({
          error:
            'Gemini đang nhận quá nhiều yêu cầu. ' +
            'Bạn hãy chờ một chút rồi thử lại nhé.',
        });
      }

      // Máy chủ Gemini quá tải.
      if (
        status === 503 ||
        getErrorCode(error) === 'UNAVAILABLE'
      ) {
        return res.status(503).json({
          error:
            'Máy chủ Gemini hiện đang quá tải. ' +
            'Vui lòng thử lại sau ít phút nhé.',
        });
      }

      // Lỗi kết nối hoặc hết thời gian chờ.
      if (
        ['ECONNRESET', 'ETIMEDOUT', 'EAI_AGAIN'].includes(
          String(error?.code || '').toUpperCase(),
        ) ||
        /fetch failed|timed out|connection reset/i.test(message)
      ) {
        return res.status(503).json({
          error:
            'Không thể kết nối đến Gemini lúc này. ' +
            'Vui lòng kiểm tra mạng và thử lại nhé.',
        });
      }

      // API key hoặc quyền truy cập sai.
      if (status === 401 || status === 403) {
        return res.status(500).json({
          error:
            'Không thể xác thực với Gemini. ' +
            'Vui lòng kiểm tra API key và quyền sử dụng API.',
        });
      }

      return res.status(500).json({
        error:
          'Không thể phân tích ảnh lúc này. ' +
          'Bạn vui lòng thử lại sau nhé.',
      });
    }
  },
);

// ======================================================
// 10. XỬ LÝ LỖI UPLOAD VÀ MÁY CHỦ
// ======================================================

app.use((error, req, res, next) => {
  if (error instanceof multer.MulterError) {
    const status =
      error.code === 'LIMIT_FILE_SIZE' ? 413 : 400;

    return res.status(status).json({
      error:
        error.code === 'LIMIT_FILE_SIZE'
          ? 'Ảnh quá lớn. Vui lòng chọn ảnh dưới 8 MB.'
          : 'Không thể tải ảnh lên. Vui lòng thử lại nhé.',
    });
  }

  console.error('Lỗi máy chủ:', error.message);

  return res.status(500).json({
    error: 'Máy chủ gặp lỗi. Vui lòng thử lại sau nhé.',
  });
});

// ======================================================
// 11. KHỞI ĐỘNG SERVER
// ======================================================

app.listen(port, '0.0.0.0', () => {
  console.log(`Food AI API đang chạy tại cổng ${port}`);
  console.log(`Gemini model: ${GEMINI_MODEL}`);
});
