#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Telegram бот для отслеживания курса USD/UAH с сайта Minfin
"""

import requests
from bs4 import BeautifulSoup
import json
import os
from datetime import datetime
import time
import threading

# Конфигурация
BOT_TOKEN = "8161367740:AAG3TmazNdEWybwPGIiM8NW8-2jYFJ5tfcw"
API_URL = f"https://api.telegram.org/bot{BOT_TOKEN}"
MINFIN_URL = "https://minfin.com.ua/currency/usd/"
HISTORY_FILE = "currency_history.json"
USERS_FILE = "users.json"
CHECK_INTERVAL = 300  # Проверка каждые 5 минут (300 секунд)

def load_history():
    """Загрузка истории курсов"""
    if os.path.exists(HISTORY_FILE):
        with open(HISTORY_FILE, 'r', encoding='utf-8') as f:
            return json.load(f)
    return {}

def save_history(history):
    """Сохранение истории курсов"""
    with open(HISTORY_FILE, 'w', encoding='utf-8') as f:
        json.dump(history, f, ensure_ascii=False, indent=2)

def load_users():
    """Загрузка списка пользователей"""
    if os.path.exists(USERS_FILE):
        with open(USERS_FILE, 'r', encoding='utf-8') as f:
            return json.load(f)
    return []

def save_users(users):
    """Сохранение списка пользователей"""
    with open(USERS_FILE, 'w', encoding='utf-8') as f:
        json.dump(users, f, ensure_ascii=False, indent=2)

def get_usd_rate():
    """Получение курса USD/UAH с сайта Minfin"""
    try:
        headers = {
            'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36'
        }
        response = requests.get(MINFIN_URL, headers=headers, timeout=10)
        response.raise_for_status()
        
        soup = BeautifulSoup(response.text, 'html.parser')
        
        # Поиск курса покупки и продажи
        buy_rate = None
        sell_rate = None
        
        # Ищем таблицу с курсами
        rate_elements = soup.find_all('div', class_='sc-1x32wa2-9')
        
        if len(rate_elements) >= 2:
            buy_text = rate_elements[0].get_text(strip=True)
            sell_text = rate_elements[1].get_text(strip=True)
            
            # Удаляем изменение (если есть дефис или плюс, берем только первое число)
            buy_text = buy_text.split('-')[0].split('+')[0].strip()
            sell_text = sell_text.split('-')[0].split('+')[0].strip()
            
            buy_rate = float(buy_text.replace(',', '.'))
            sell_rate = float(sell_text.replace(',', '.'))
        else:
            # Альтернативный метод поиска
            rate_divs = soup.find_all('div', class_='mfcur-table-cur')
            for div in rate_divs:
                text = div.get_text(strip=True)
                # Убираем изменение курса
                text = text.split('-')[0].split('+')[0].strip()
                text = text.replace(',', '.')
                # Проверяем что это число
                try:
                    rate = float(text)
                    if buy_rate is None:
                        buy_rate = rate
                    else:
                        sell_rate = rate
                        break
                except ValueError:
                    continue
        
        if buy_rate and sell_rate:
            avg_rate = (buy_rate + sell_rate) / 2
            return {
                'buy': buy_rate,
                'sell': sell_rate,
                'avg': round(avg_rate, 2),
                'timestamp': datetime.now().isoformat()
            }
        
        return None
        
    except Exception as e:
        print(f"Ошибка при получении курса: {e}")
        return None

def calculate_change(current_rate, history):
    """Вычисление изменения курса"""
    if not history:
        return None, None, None
    
    # Берем последний сохраненный курс
    last_entry = history.get('last')
    if not last_entry:
        return None, None, None
    
    last_rate = last_entry.get('avg')
    if not last_rate:
        return None, None, None
    
    change = current_rate - last_rate
    change_percent = (change / last_rate) * 100
    
    return change, change_percent, last_rate

def format_message(rate_info, change, change_percent, previous_rate=None):
    """Форматирование сообщения"""
    if not rate_info:
        return "❌ Не удалось получить курс валюты"
    
    avg = rate_info['avg']
    current_time = datetime.now().strftime('%d.%m.%Y %H:%M')
    
    message = f"💵 <b>Текущий курс:</b> 1 USD = {avg:.2f} UAH\n\n"
    
    if change is not None and change_percent is not None and previous_rate is not None:
        if change > 0:
            emoji = "📈"
            direction = "вырос"
            sign = "+"
        elif change < 0:
            emoji = "📉"
            direction = "упал"
            sign = ""
        else:
            message += "➡️ Без изменений"
            message += f"\n\n🕐 {current_time}"
            return message
        
        message += f"📊 <b>Предыдущий курс:</b> {previous_rate:.2f} UAH\n\n"
        message += f"{emoji} <b>Доллар {direction}</b>\n"
        message += f"Изменение: {sign}{abs(change):.2f} грн ({sign}{abs(change_percent):.2f}%)\n\n"
        message += f"🕐 {current_time}"
    else:
        message += f"🕐 {current_time}"
    
    return message

def send_message(chat_id, text):
    """Отправка сообщения в Telegram"""
    try:
        url = f"{API_URL}/sendMessage"
        data = {
            'chat_id': chat_id,
            'text': text,
            'parse_mode': 'HTML'
        }
        response = requests.post(url, data=data)
        return response.json()
    except Exception as e:
        print(f"Ошибка отправки сообщения: {e}")
        return None

def check_rate_changes():
    """Фоновая проверка изменения курса"""
    print("🔄 Запущена автоматическая проверка курса")
    
    while True:
        try:
            time.sleep(CHECK_INTERVAL)
            
            history = load_history()
            users = load_users()
            
            if not users:
                continue
            
            # Получаем текущий курс
            rate_info = get_usd_rate()
            
            if not rate_info:
                continue
            
            # Вычисляем изменение
            change, change_percent, previous_rate = calculate_change(rate_info['avg'], history)
            
            # Если курс изменился, уведомляем пользователей
            if change is not None and change != 0:
                message_text = format_message(rate_info, change, change_percent, previous_rate)
                
                print(f"💱 Курс изменился с {previous_rate:.2f} на {rate_info['avg']:.2f}! Уведомляем {len(users)} пользователей")
                
                for user_id in users:
                    send_message(user_id, message_text)
                    time.sleep(0.5)  # Задержка между отправками
                
                # Сохраняем новый курс в историю
                history['last'] = rate_info
                save_history(history)
            
        except Exception as e:
            print(f"Ошибка в проверке курса: {e}")
            continue

def get_updates(offset=None):
    """Получение обновлений от Telegram"""
    try:
        url = f"{API_URL}/getUpdates"
        params = {'timeout': 30, 'offset': offset}
        response = requests.get(url, params=params)
        return response.json()
    except Exception as e:
        print(f"Ошибка получения обновлений: {e}")
        return None

def main():
    """Основная функция бота"""
    print("🤖 Бот запущен и ожидает команды...")
    offset = None
    history = load_history()
    users = load_users()
    
    # Запускаем фоновую проверку курса
    checker_thread = threading.Thread(target=check_rate_changes, daemon=True)
    checker_thread.start()
    
    while True:
        try:
            updates = get_updates(offset)
            
            if not updates or not updates.get('ok'):
                continue
            
            for update in updates.get('result', []):
                offset = update['update_id'] + 1
                
                message = update.get('message')
                if not message:
                    continue
                
                chat_id = message['chat']['id']
                text = message.get('text', '')
                
                # Автоматически добавляем пользователя в список
                if chat_id not in users:
                    users.append(chat_id)
                    save_users(users)
                    print(f"➕ Новый пользователь: {chat_id}")
                
                if text.startswith('/start'):
                    welcome_msg = (
                        "👋 Привет! Я бот для отслеживания курса USD/UAH.\n\n"
                        "📌 Команды:\n"
                        "/course - Показать текущий курс\n\n"
                        "🔔 Вы автоматически подписаны на уведомления!\n"
                        "Я буду сообщать, когда курс изменится."
                    )
                    send_message(chat_id, welcome_msg)
                
                elif text.startswith('/course'):
                    print(f"Получена команда /course от {chat_id}")
                    
                    # Получаем текущий курс
                    rate_info = get_usd_rate()
                    
                    if rate_info:
                        # Вычисляем изменение
                        change, change_percent, previous_rate = calculate_change(
                            rate_info['avg'], history
                        )
                        
                        # Формируем и отправляем сообщение
                        message_text = format_message(
                            rate_info, change, change_percent, previous_rate
                        )
                        send_message(chat_id, message_text)
                        
                        # Обновляем историю только при ручном запросе если это первый запрос
                        if change is None:
                            history['last'] = rate_info
                            save_history(history)
                    else:
                        send_message(
                            chat_id,
                            "❌ Не удалось получить курс. Попробуйте позже."
                        )
        
        except KeyboardInterrupt:
            print("\n👋 Бот остановлен")
            break
        except Exception as e:
            print(f"Ошибка в главном цикле: {e}")
            continue

if __name__ == "__main__":
    main()
